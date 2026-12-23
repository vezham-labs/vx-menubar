import SwiftUI
import Synchronization

struct CleanSessionCounts: Sendable, Equatable {
  var clean = 0
  var uninstall = 0
  var optimize = 0
  var other = 0
  var total: Int { clean + uninstall + optimize + other }

  var verified: [MaintenanceEvent] = []

  private struct History: Decodable {
    struct Session: Decodable {
      struct Actions: Decodable {
        let failed: Int
        let removed, trashed, rebuilt: UInt64?
      }
      let command: String
      let runId, attribution, endedAt: String?
      let items, failedTasks: Int?
      let actions: Actions?

      func verified(using formatter: DateFormatter) -> MaintenanceEvent? {
        guard let runId, runId.wholeMatch(of: /[a-zA-Z0-9_-]{1,96}/) != nil,
          attribution == "run", let endedAt, let ended = formatter.date(from: endedAt),
          formatter.string(from: ended) == endedAt,
          let items, items > 0, failedTasks == 0, let actions, actions.failed == 0
        else { return nil }

        // vx-bot/NOTE: Uninstall can remove many files per app. Confirm successful
        // actions, then use the session's app count rather than its deletion count.
        let count = UInt64(items)
        let kind: MaintenanceEvent.Kind
        switch command {
        case "uninstall":
          guard let removed = actions.removed, let trashed = actions.trashed,
            removed >= count || trashed >= count - removed
          else { return nil }
          kind = .uninstall
        case "optimize":
          guard actions.rebuilt == count else { return nil }
          kind = .optimize
        default: return nil
        }
        return MaintenanceEvent(id: runId, kind: kind, items: count, ended: ended)
      }
    }
    let sessions: [Session]
  }

  @concurrent static func load(executable: URL, run: CleanModel.Runner = MoleProcess.run) async
    -> Self?
  {
    // vx-bot/NOTE: The CLI also emits deletion details. Keep the response transient
    // and bounded. Decode only session metadata, never deletion paths.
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
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    guard status == 0, !Task.isCancelled, let data = buffer.withLock({ $0 }),
      let history = try? decoder.decode(History.self, from: data),
      history.sessions.count <= 20
    else { return nil }

    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
    let byID = Dictionary(grouping: history.sessions, by: \.runId)
    return history.sessions.reduce(into: Self()) { counts, session in
      if byID[session.runId]?.count == 1, let run = session.verified(using: formatter) {
        counts.verified.append(run)
      }
      switch session.command {
      case "clean": counts.clean += 1
      case "uninstall": counts.uninstall += 1
      case "optimize": counts.optimize += 1
      default: counts.other += 1
      }
    }
  }
}

extension MoleReport.Summary {
  var cleanedSpace: (bytes: UInt64, partial: Bool)? {
    guard !empty else { return nil }
    if space == "Partially measured" { return (0, true) }
    // vx-bot/NOTE: Mole's bytes_to_human reports rounded decimal units.
    guard let size = space.wholeMatch(of: /([0-9]+(?:\.[0-9]+)?) ?([KMGT]?B)(\+?)/),
      let bytes = PulseTotals.bytes(String(size.1), unit: String(size.2))
    else { return nil }
    return (bytes, !size.3.isEmpty)
  }
}

struct CleanHistory: View {
  let totals: PulseTotals
  @State private var expanded = false
  @State private var loading = false
  @State private var counts: CleanSessionCounts?

  var body: some View {
    DisclosureGroup(isExpanded: $expanded) {
      VStack(alignment: .leading, spacing: 6) {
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
            }
            Text("Pulse includes verified app removals and optimizations once per session.")
              .font(.caption).foregroundStyle(.secondary)
          }
        } else {
          Text("Couldn’t read Mole history.").foregroundStyle(.secondary)
        }
      }.padding(.top, 5)
    } label: {
      Label("Recent Mole sessions", systemImage: "clock.arrow.circlepath")
        .fontWeight(.semibold)
        .help("Read the last 20 sessions and add verified app removals and optimizations to Pulse")
    }
    .fixedSize(horizontal: false, vertical: true)
    .task(id: expanded) {
      counts = nil
      loading = expanded
      guard expanded, let cli = MoleInstallation.find() else {
        loading = false
        return
      }
      let result = await CleanSessionCounts.load(executable: cli.url)
      guard !Task.isCancelled, expanded else { return }
      if let result { totals.recordSessions(result.verified) }
      counts = result
      loading = false
    }
    .onDisappear { expanded = false }
  }

  private func metric(_ label: String, _ count: Int) -> some View {
    VStack(spacing: 2) {
      Text(count.formatted()).font(.headline).monospacedDigit()
      Text(label).font(.caption).lineLimit(1).minimumScaleFactor(0.8).foregroundStyle(.secondary)
    }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
  }
}
