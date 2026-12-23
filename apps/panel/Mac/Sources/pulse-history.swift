import SwiftUI
import Synchronization

struct PulseSessionCounts: Sendable, Equatable {
  var clean = 0
  var uninstall = 0
  var optimize = 0
  var other = 0
  var total: Int { clean + uninstall + optimize + other }

  struct Run: Equatable, Sendable {
    enum Kind { case uninstall, optimize }
    let id: String
    let kind: Kind
    let items: UInt64
    let ended: Date
  }
  var verified: [Run] = []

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

      func verified(using formatter: DateFormatter) -> Run? {
        guard let runId, runId.wholeMatch(of: /[a-zA-Z0-9_-]{1,96}/) != nil,
          attribution == "run", let endedAt, let ended = formatter.date(from: endedAt),
          formatter.string(from: ended) == endedAt,
          let items, items > 0, failedTasks == 0, let actions, actions.failed == 0
        else { return nil }

        // vx-bot/NOTE: Uninstall can remove many files per app. Confirm successful
        // actions, then use the session's app count rather than its deletion count.
        let count = UInt64(items)
        let kind: Run.Kind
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
        return Run(id: runId, kind: kind, items: count, ended: ended)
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

@MainActor
final class PulseTotals: ObservableObject {
  struct Ledger: Codable, Equatable {
    var seen: [String: Date] = [:]
    var appsThrough = Date.distantPast
    var optimizationsThrough = Date.distantPast

    // vx-bot/NOTE: Keep a window for overlapping, out-of-order results. Retire
    // whole timestamp groups so replaying an evicted run cannot add it again.
    mutating func trim() {
      guard seen.count > 128 else { return }
      let cutoff = seen.values.sorted(by: >)[128]
      seen = seen.filter { $0.value > cutoff }
      appsThrough = max(appsThrough, cutoff)
      optimizationsThrough = max(optimizationsThrough, cutoff)
    }
  }

  struct Values: Codable, Equatable {
    var ledger: Ledger?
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

  func recordSessions(_ counts: PulseSessionCounts, now: Date = .now) {
    var next = values
    var ledger = next.ledger ?? Ledger()
    for run in counts.verified where run.ended <= now && ledger.seen[run.id] == nil {
      let uninstall = run.kind == .uninstall
      guard run.ended > (uninstall ? ledger.appsThrough : ledger.optimizationsThrough) else {
        continue
      }
      let current = uninstall ? next.apps : next.optimizations
      let (sum, overflow) = (current ?? 0).addingReportingOverflow(run.items)
      guard !overflow else { continue }
      if uninstall { next.apps = sum } else { next.optimizations = sum }
      ledger.seen[run.id] = run.ended
    }
    guard next != values else { return }
    ledger.trim()
    next.ledger = ledger
    _ = save(next)
  }

  func setStarting(spaceGB: String, apps: String, optimizations: String, now: Date = .now) -> Bool {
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
    // vx-bot/NOTE: Edited app and optimization counts are current balances,
    // including any older sessions that haven't been fetched yet.
    if next.apps != values.apps || next.optimizations != values.optimizations {
      var ledger = next.ledger ?? Ledger()
      if next.apps != values.apps { ledger.appsThrough = now }
      if next.optimizations != values.optimizations { ledger.optimizationsThrough = now }
      next.ledger = ledger
    }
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

struct PulseRecentActivity: View {
  @ObservedObject var totals: PulseTotals
  var desktop: PulseMoleDesktop.Totals?
  @State private var expanded = false
  @State private var loading = false
  @State private var counts: PulseSessionCounts?
  @State private var editing = false
  @State private var space = ""
  @State private var apps = ""
  @State private var optimizations = ""
  @State private var invalid = false

  var body: some View {
    let values = totals.values
    VStack(alignment: .leading, spacing: 8) {
      if let desktop {
        HStack(spacing: 4) {
          metric("Cleaned", desktop.amount)
          metric("Apps removed", desktop.apps.formatted())
          metric("Optimizations", desktop.optimizations.formatted())
        }
        .help("Mole Desktop lifetime totals")
        .accessibilityLabel("Mole Desktop lifetime totals")
      } else {
        panelTotals(values)
      }
      DisclosureGroup(isExpanded: $expanded) {
        VStack(alignment: .leading, spacing: 7) {
          if loading {
            ProgressView().controlSize(.small)
          } else if editing {
            editor
          } else {
            if desktop != nil {
              Text("Panel totals").fontWeight(.medium)
              panelTotals(values)
              Text("Mole Desktop totals above are separate to avoid counting a session twice.")
                .font(.caption).foregroundStyle(.secondary)
              Divider()
            }
            sessions
            Text(
              "Panel tracks cleanup sizes. Opening this section adds verified app removals and optimizations from the last 20 Mole sessions."
            )
            .font(.caption).foregroundStyle(.secondary)
            if values.partial {
              Text("Some cleanup sizes were incomplete.").font(.caption).foregroundStyle(.secondary)
            }
            Button(values.hasStartingValues ? "Edit Panel totals" : "Set Panel starting totals") {
              space = values.startingGB
              apps = values.apps.map(String.init) ?? ""
              optimizations = values.optimizations.map(String.init) ?? ""
              invalid = false
              editing = true
            }.controlSize(.small)
          }
        }.padding(.top, 5)
      } label: {
        Label(
          desktop == nil ? "Recent Mole sessions" : "Mole Desktop · Recent sessions",
          systemImage: "clock.arrow.circlepath"
        )
        .fontWeight(.semibold)
        .help("Read up to 20 sessions and update verified app and optimization totals")
      }
    }
    .font(.callout)
    .fixedSize(horizontal: false, vertical: true)
    .padding(.horizontal, 14).padding(.vertical, 10)
    .panelGlass(in: PanelView.cardShape, interactive: false)
    .task(id: expanded) {
      editing = false
      counts = nil
      loading = expanded
      guard expanded, let cli = MoleInstallation.find() else {
        loading = false
        return
      }
      let result = await PulseSessionCounts.load(executable: cli.url)
      guard !Task.isCancelled, expanded else { return }
      if let result { totals.recordSessions(result) }
      counts = result
      loading = false
    }
    .onDisappear { expanded = false }
  }

  private func panelTotals(_ values: PulseTotals.Values) -> some View {
    HStack(spacing: 4) {
      metric("Cleaned", amount(values))
      metric("Apps removed", values.apps?.formatted() ?? "—")
      metric("Optimizations", values.optimizations?.formatted() ?? "—")
    }
  }

  @ViewBuilder private var sessions: some View {
    if let counts {
      if counts.total == 0 {
        Text("No recent sessions").foregroundStyle(.secondary)
      } else {
        HStack {
          metric("Clean", String(counts.clean))
          metric("Uninstall", String(counts.uninstall))
          metric("Optimize", String(counts.optimize))
          if counts.other > 0 { metric("Other", String(counts.other)) }
        }
      }
    } else {
      Text("Couldn’t read Mole history.").foregroundStyle(.secondary)
    }
  }

  @ViewBuilder private var editor: some View {
    Text(
      "Enter space cleaned before Panel and current counts. Edited counts include all sessions up to now. Leave a field blank to clear it."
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
