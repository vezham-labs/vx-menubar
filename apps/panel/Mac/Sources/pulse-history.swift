import Combine
import Foundation

struct PulseMaintenanceRecord: Codable, Equatable, Identifiable {
  enum Kind: String, Codable {
    case cleaned = "cleaned"
    case apps = "apps removed"
    case optimized = "optimizations"

    var title: String {
      switch self {
      case .cleaned: "Cleanup history"
      case .apps: "App removal history"
      case .optimized: "Optimization history"
      }
    }
  }
  var id = UUID()
  let kind: Kind
  let date: Date
  let amount: UInt64
  var partial = false
}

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
    private var recent: [PulseMaintenanceRecord]?
    var dollarsPerGB: Decimal?
    var rate: Decimal { dollarsPerGB ?? Decimal(60) / 100 }
    var estimatedValue: Decimal? {
      guard let total, total > 0, rate > 0 else { return nil }
      return Decimal(total) * rate / 1_000_000_000
    }

    func history(_ kind: PulseMaintenanceRecord.Kind) -> [PulseMaintenanceRecord] {
      (recent ?? []).filter { $0.kind == kind }
    }

    mutating func append(_ entry: PulseMaintenanceRecord) {
      let rows = (history(entry.kind) + [entry]).sorted { $0.date > $1.date }
      recent = (recent ?? []).filter { $0.kind != entry.kind } + rows.prefix(20)
    }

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

  func recordClean(bytes: UInt64, partial: Bool, now: Date = .now) {
    var next = values
    let (sum, overflow) = next.cleaned.addingReportingOverflow(bytes)
    guard !overflow else { return }
    next.cleaned = sum
    next.partial = next.partial || partial
    next.append(.init(kind: .cleaned, date: now, amount: bytes, partial: partial))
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
      next.append(.init(kind: uninstall ? .apps : .optimized, date: run.ended, amount: run.items))
      ledger.seen[run.id] = run.ended
    }
    guard next != values else { return }
    ledger.trim()
    next.ledger = ledger
    _ = save(next)
  }

  func setStarting(
    spaceGB: String, apps: String, optimizations: String, price: String? = nil, now: Date = .now
  ) -> Bool {
    let input = [spaceGB, apps, optimizations].map {
      $0.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var next = values
    let separator = Locale.current.decimalSeparator ?? "."
    if let price {
      let amount = price.trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: separator, with: ".")
      guard amount.wholeMatch(of: /[0-9]{1,4}(?:\.[0-9]{1,4})?/) != nil,
        let rate = Decimal(string: amount, locale: Locale(identifier: "en_US_POSIX"))
      else { return false }
      next.dollarsPerGB = rate
    }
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
