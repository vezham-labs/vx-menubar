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

// vx-bot/NOTE: Mole history is a bounded list of sessions. It cannot supply
// lifetime totals. Keep user-entered starting figures separate from live sums.
@MainActor
final class PulseTotals: ObservableObject {
  struct Values: Codable, Equatable {
    var cleaned: UInt64 = 0
    var partial = false
    var startingBytes: UInt64?
    var apps: UInt64?
    var optimizations: UInt64?
    var hasStartingValues: Bool { startingBytes != nil || apps != nil || optimizations != nil }

    var total: UInt64? {
      let (bytes, overflow) = cleaned.addingReportingOverflow(startingBytes ?? 0)
      return overflow || bytes > UInt64(Int64.max) ? nil : bytes
    }

    var startingGB: String {
      guard let startingBytes else { return "" }
      return NSDecimalNumber(decimal: Decimal(startingBytes) / 1_000_000_000).stringValue
    }
  }

  private static let key = "panel.pulse.totals"
  private let defaults: UserDefaults
  @Published private(set) var values = Values()

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    if let data = defaults.data(forKey: Self.key),
      let stored = try? JSONDecoder().decode(Values.self, from: data), stored.total != nil
    {
      values = stored
    }
  }

  func recordClean(_ summary: MoleReport.Summary) {
    guard !summary.empty else { return }
    var next = values
    if summary.space == "Partially measured" {
      next.partial = true
    } else {
      guard let size = summary.space.wholeMatch(of: /([0-9]+(?:\.[0-9]+)?) ?([KMGT]?B)(\+?)/),
        let bytes = Self.bytes(String(size.1), unit: String(size.2))
      else { return }
      let (sum, overflow) = next.cleaned.addingReportingOverflow(bytes)
      guard !overflow else { return }
      next.cleaned = sum
      next.partial = next.partial || !size.3.isEmpty
    }
    _ = save(next)
  }

  func setStarting(spaceGB: String, apps: String, optimizations: String) -> Bool {
    let input = [spaceGB, apps, optimizations].map {
      $0.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var next = values
    let separator = Locale.current.decimalSeparator ?? "."
    let gb = input[0].replacingOccurrences(of: separator, with: ".")
    next.startingBytes = Self.bytes(gb, unit: "GB")
    next.apps = UInt64(input[1])
    next.optimizations = UInt64(input[2])
    guard input[0].isEmpty || next.startingBytes != nil,
      input[1].isEmpty || next.apps != nil,
      input[2].isEmpty || next.optimizations != nil
    else { return false }
    return save(next)
  }

  private func save(_ next: Values) -> Bool {
    guard next.total != nil, let data = try? JSONEncoder().encode(next) else { return false }
    defaults.set(data, forKey: Self.key)
    values = next
    return true
  }

  private static func bytes(_ input: String, unit: String) -> UInt64? {
    // vx-bot/NOTE: Mole's bytes_to_human reports decimal units, rounded for display.
    guard input.wholeMatch(of: /[0-9]{1,19}(?:\.[0-9]{1,12})?/) != nil,
      var amount = Decimal(string: input, locale: Locale(identifier: "en_US_POSIX")),
      let power = ["B", "KB", "MB", "GB", "TB"].firstIndex(of: unit)
    else { return nil }
    for _ in 0..<power { amount *= 1000 }
    guard amount <= Decimal(Int64.max) else { return nil }
    let value = NSDecimalNumber(decimal: amount).uint64Value
    return Decimal(value) == amount ? value : nil
  }
}

private struct PulseTotalsCard: View {
  @ObservedObject var totals: PulseTotals
  @State private var editing = false
  @State private var space = ""
  @State private var apps = ""
  @State private var optimizations = ""
  @State private var invalid = false

  var body: some View {
    let values = totals.values
    VStack(alignment: .leading, spacing: 7) {
      HStack {
        Text(editing ? "Starting totals" : "Maintenance totals").fontWeight(.semibold)
        Spacer()
        if !editing {
          Button(values.hasStartingValues ? "Edit totals" : "Set starting totals") {
            space = values.startingGB
            apps = values.apps.map(String.init) ?? ""
            optimizations = values.optimizations.map(String.init) ?? ""
            invalid = false
            editing = true
          }.controlSize(.small)
        }
      }
      if editing {
        Text(
          "Enter earlier totals only. Panel adds its own cleanup sizes separately. Leave a field blank to clear it."
        )
        .font(.caption).foregroundStyle(.secondary)
        field("Cleaned (GB)", text: $space)
        field("Apps removed", text: $apps)
        field("Optimizations", text: $optimizations)
        if invalid { Text("Check the size and use whole numbers for counts.").font(.caption) }
        HStack {
          Spacer()
          Button("Cancel") { editing = false }.buttonStyle(.glass)
          Button("Save") {
            invalid = !totals.setStarting(spaceGB: space, apps: apps, optimizations: optimizations)
            if !invalid { editing = false }
          }.buttonStyle(.glassProminent)
        }.controlSize(.small)
      } else {
        HStack(spacing: 4) {
          metric("Cleaned", amount(values))
          metric("Apps removed", values.apps?.formatted() ?? "—")
          metric("Optimizations", values.optimizations?.formatted() ?? "—")
        }
        Text("Panel adds reported cleanup sizes. App and optimization counts are entered manually.")
          .font(.caption).foregroundStyle(.secondary)
        if values.partial {
          Text("Some cleanup sizes were incomplete.").font(.caption).foregroundStyle(.secondary)
        }
      }
    }
    .font(.callout)
    .fixedSize(horizontal: false, vertical: true)
    .padding(.horizontal, 14).padding(.vertical, 10)
    .panelGlass(in: PanelView.cardShape, interactive: false)
  }

  private func amount(_ values: PulseTotals.Values) -> String {
    guard let total = values.total else { return "—" }
    if total == 0 { return values.partial ? "—" : "0 B" }
    return ByteCountFormatter.string(fromByteCount: Int64(total), countStyle: .decimal)
      + (values.partial ? "+" : "")
  }

  private func field(_ label: String, text: Binding<String>) -> some View {
    HStack {
      Text(label)
      Spacer()
      TextField(label, text: text).labelsHidden()
        .multilineTextAlignment(.trailing).frame(width: 110)
        .accessibilityLabel(Text(label))
    }
  }

  private func metric(_ title: String, _ value: String) -> some View {
    VStack(spacing: 2) {
      Text(value).font(.headline).lineLimit(1).minimumScaleFactor(0.75).monospacedDigit()
      Text(title).font(.caption).foregroundStyle(.secondary)
    }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
  }
}

struct PulseRecentActivity: View {
  @ObservedObject var totals: PulseTotals
  @State private var expanded = false
  @State private var loading = false
  @State private var counts: PulseSessionCounts?

  var body: some View {
    PulseTotalsCard(totals: totals)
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
