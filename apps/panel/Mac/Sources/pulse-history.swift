import SwiftUI

struct MaintenanceEvent: Equatable, Sendable {
  enum Kind { case uninstall, optimize }
  let id: String
  let kind: Kind
  let items: UInt64
  let ended: Date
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

  func recordClean(bytes: UInt64, partial: Bool) {
    var next = values
    let (sum, overflow) = next.cleaned.addingReportingOverflow(bytes)
    guard !overflow else { return }
    next.cleaned = sum
    next.partial = next.partial || partial
    _ = save(next)
  }

  func recordSessions(_ events: [MaintenanceEvent], now: Date = .now) {
    var next = values
    var ledger = next.ledger ?? Ledger()
    for run in events where run.items > 0 && run.ended <= now && ledger.seen[run.id] == nil {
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

  nonisolated static func bytes(_ input: String, unit: String) -> UInt64? {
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
  @State private var expanded = false
  @State private var editing = false
  @State private var space = ""
  @State private var apps = ""
  @State private var optimizations = ""
  @State private var invalid = false

  var body: some View {
    let values = totals.values
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 4) {
        metric("cleaned", amount(values))
        metric("apps removed", values.apps?.formatted() ?? "—")
        metric("optimizations", values.optimizations?.formatted() ?? "—")
      }
      DisclosureGroup(isExpanded: $expanded) {
        VStack(alignment: .leading, spacing: 7) {
          if editing {
            editor
          } else {
            Text(
              "Panel saves totals on this Mac. Open history in Clean to include verified app removals and optimizations."
            )
            .font(.caption).foregroundStyle(.secondary)
            if values.partial {
              Text("Some cleanup sizes were incomplete.").font(.caption).foregroundStyle(.secondary)
            }
            Button(values.hasStartingValues ? "Edit totals" : "Set starting totals") {
              space = values.startingGB
              apps = values.apps.map(String.init) ?? ""
              optimizations = values.optimizations.map(String.init) ?? ""
              invalid = false
              editing = true
            }.controlSize(.small)
          }
        }.padding(.top, 5)
      } label: {
        Label("Maintenance totals", systemImage: "chart.bar")
          .fontWeight(.semibold)
          .help("Review and edit totals saved on this Mac")
      }
    }
    .font(.callout)
    .fixedSize(horizontal: false, vertical: true)
    .padding(.horizontal, 14).padding(.vertical, 10)
    .panelGlass(in: PanelView.cardShape, interactive: false)
    .onChange(of: expanded) { editing = false }
    .onDisappear { expanded = false }
  }

  @ViewBuilder private var editor: some View {
    Text(
      "Enter space cleaned before Panel and current counts. Blank fields clear the starting values."
    )
    .font(.caption).foregroundStyle(.secondary)
    field("Prior cleanup (GB)", text: $space)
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
