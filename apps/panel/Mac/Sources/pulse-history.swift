import SwiftUI
import Synchronization

struct PulseSessionCounts: Sendable, Equatable {
  var clean = 0
  var uninstall = 0
  var optimize = 0
  var other = 0
  var total: Int { clean + uninstall + optimize + other }

  private struct History: Decodable {
    struct Session: Decodable { let command: String }
    let sessions: [Session]
  }

  @concurrent static func load(executable: URL, run: CleanModel.Runner = MoleProcess.run) async
    -> Self?
  {
    // vx-bot/NOTE: The CLI also emits deletion details. Keep the response transient
    // and bounded, and decode only commands so no paths reach the view.
    let buffer = Mutex<Data?>(Data())
    let status = try? await run(executable, .history) { line in
      buffer.withLock { data in
        guard let count = data?.count, count + line.utf8.count <= 128 * 1024 else {
          data = nil
          return
        }
        data?.append(contentsOf: line.utf8)
      }
    }
    guard status == 0, !Task.isCancelled, let data = buffer.withLock({ $0 }),
      let history = try? JSONDecoder().decode(History.self, from: data),
      history.sessions.count <= 20
    else { return nil }

    return history.sessions.reduce(into: Self()) { counts, session in
      switch session.command {
      case "clean": counts.clean += 1
      case "uninstall": counts.uninstall += 1
      case "optimize": counts.optimize += 1
      default: counts.other += 1
      }
    }
  }
}

struct PulseRecentActivity: View {
  @State private var expanded = false
  @State private var loading = false
  @State private var counts: PulseSessionCounts?

  var body: some View {
    DisclosureGroup(isExpanded: $expanded) {
      if loading {
        ProgressView().controlSize(.small)
      } else if let counts {
        if counts.total == 0 {
          Text("No recent sessions").foregroundStyle(.secondary)
        } else {
          HStack {
            metric("Clean", counts.clean)
            metric("Uninstall", counts.uninstall)
            metric("Optimize", counts.optimize)
            if counts.other > 0 { metric("Other", counts.other) }
          }.padding(.top, 5)
        }
      } else {
        Text("Couldn’t read Mole history.").foregroundStyle(.secondary)
      }
    } label: {
      Label("Recent Mole sessions", systemImage: "clock.arrow.circlepath")
        .fontWeight(.semibold)
    }
    .font(.callout)
    .help("Show counts by command for up to 20 recent Mole CLI sessions")
    .padding(.horizontal, 14).padding(.vertical, 10)
    .panelGlass(in: PanelView.cardShape, interactive: false)
    .task(id: expanded) {
      counts = nil
      loading = expanded
      guard expanded, let cli = MoleInstallation.find() else {
        loading = false
        return
      }
      let result = await PulseSessionCounts.load(executable: cli.url)
      guard !Task.isCancelled else { return }
      counts = result
      loading = false
    }
    .onDisappear { expanded = false }
  }

  private func metric(_ name: String, _ count: Int) -> some View {
    VStack(spacing: 2) {
      Text(String(count)).font(.headline).monospacedDigit()
      Text(name).font(.caption).foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity)
    .accessibilityElement(children: .combine)
  }
}
