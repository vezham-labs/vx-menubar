import Foundation
import Testing

@testable import Panel

@MainActor
struct PulseTotalsTests {
  private func withTotals(_ body: (PulseTotals, UserDefaults) -> Void) throws {
    let suite = "app.vezham.panel.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    body(PulseTotals(defaults: defaults), defaults)
  }

  @Test func accumulatesDecimalSizesAndPersistsWithoutInferringAppsFromFiles() throws {
    try withTotals { totals, defaults in
      #expect(totals.values.total == 0)
      for bytes: UInt64 in [500, 25_000, 1_500_000, 1_000_000_000, 250_000_000_000] {
        totals.recordClean(bytes: bytes, partial: false)
      }
      let stored = PulseTotals(defaults: defaults)
      #expect(stored.values == totals.values)
      #expect(stored.values.total == 251_001_525_500)
      #expect(!stored.values.partial)
      #expect(!stored.values.hasStartingValues)
      #expect(stored.values.apps == nil && stored.values.optimizations == nil)
    }
  }

  @Test func invalidSizesCannotReplaceLocalTotalsAndPartialFlagsPersist() throws {
    try withTotals { totals, defaults in
      totals.recordClean(bytes: .max, partial: false)
      #expect(totals.values == PulseTotals.Values())
      totals.recordClean(bytes: 0, partial: true)
      #expect(totals.values.partial && totals.values.cleaned == 0)
      totals.recordClean(bytes: 2_500_000, partial: true)
      totals.recordClean(bytes: 10_000, partial: false)
      let stored = PulseTotals(defaults: defaults)
      #expect(stored.values.partial && stored.values.cleaned == 2_510_000)
    }
  }

  @Test func startingValuesCanBeReplacedAndClearedWithoutChangingPanelHistory() throws {
    try withTotals { totals, defaults in
      totals.recordClean(bytes: 1_000_000_000, partial: false)
      #expect(totals.setStarting(spaceGB: "1.25", apps: "3", optimizations: "8"))
      let stored = PulseTotals(defaults: defaults)
      #expect(stored.values.total == 2_250_000_000)
      #expect(stored.values.startingGB == "1.25")
      #expect(stored.values.apps == 3 && stored.values.optimizations == 8)
      #expect(stored.setStarting(spaceGB: "0.000000001", apps: " 0 ", optimizations: ""))
      #expect(stored.values.total == 1_000_000_001)
      #expect(stored.values.apps == 0 && stored.values.optimizations == nil)
      #expect(stored.setStarting(spaceGB: "", apps: "", optimizations: ""))
      #expect(stored.values.total == 1_000_000_000)
      #expect(!stored.values.hasStartingValues)
    }
  }

  @Test func invalidStartingValuesCannotPartiallyReplaceExistingFigures() throws {
    try withTotals { totals, defaults in
      #expect(totals.setStarting(spaceGB: "0.4", apps: "10", optimizations: "2"))
      let saved = totals.values
      for invalid in ["-2", "1e20", "0.0000000001", "99999999999", "n/a"] {
        #expect(!totals.setStarting(spaceGB: invalid, apps: "1", optimizations: "3"))
      }
      #expect(!totals.setStarting(spaceGB: "1", apps: "2.5", optimizations: "3"))
      #expect(!totals.setStarting(spaceGB: "1", apps: "", optimizations: "-1"))
      #expect(totals.values == saved)
      #expect(PulseTotals(defaults: defaults).values == saved)
    }
  }

  private let appRun = MaintenanceEvent(
    id: "apps", kind: .uninstall, items: 2, ended: Date(timeIntervalSince1970: 1000))
  private let taskRun = MaintenanceEvent(
    id: "tasks", kind: .optimize, items: 3, ended: Date(timeIntervalSince1970: 1000))

  @Test func verifiedItemsAccumulateOnceAcrossOverlapsAndRelaunches() throws {
    let first = [appRun]
    let both = [taskRun, appRun]
    try withTotals { totals, defaults in
      totals.recordSessions(first)
      totals.recordSessions(both)
      let stored = PulseTotals(defaults: defaults)
      stored.recordSessions(both)
      #expect(stored.values.apps == 2)
      #expect(stored.values.optimizations == 3)
      #expect(stored.values.cleaned == 0)
      #expect(stored.values == totals.values)
    }
  }

  @Test func manualCountsExcludeEarlierRunsOnlyForEditedFields() throws {
    let data = [appRun, taskRun]
    let later = MaintenanceEvent(
      id: "later", kind: .uninstall, items: 2, ended: appRun.ended.addingTimeInterval(2))
    let next = [later, appRun, taskRun]
    let cutoff = appRun.ended
    try withTotals { totals, defaults in
      #expect(totals.setStarting(spaceGB: "", apps: "9", optimizations: "", now: cutoff))
      let stored = PulseTotals(defaults: defaults)
      stored.recordSessions(data)
      #expect(stored.values.apps == 9)
      #expect(stored.values.optimizations == 3)
      stored.recordSessions(next)
      #expect(stored.values.apps == 11)
      #expect(stored.values.optimizations == 3)
      #expect(stored.setStarting(spaceGB: "", apps: "", optimizations: "3"))
      stored.recordSessions(next)
      #expect(stored.values.apps == nil)
    }
  }

  @Test func evictedIDsCannotBeReplayedAndFutureRunsAreIgnored() throws {
    try withTotals { totals, defaults in
      func rows(_ i: Int) -> [MaintenanceEvent] {
        let date = Date(timeIntervalSince1970: Double(i))
        return [
          .init(id: String(i), kind: .optimize, items: 1, ended: date)
        ]
      }
      for i in 1...130 { totals.recordSessions(rows(i)) }
      let stored = PulseTotals(defaults: defaults)
      stored.recordSessions(rows(1))
      stored.recordSessions(rows(131), now: Date(timeIntervalSince1970: 130))
      #expect(stored.values.optimizations == 130)
      #expect((stored.values.ledger?.seen.count ?? 0) == 128)
    }
  }

  @Test func historyIsBoundedPerCategoryAndNeverInventsDatesForManualTotals() throws {
    let run = appRun
    try withTotals { totals, defaults in
      #expect(totals.setStarting(spaceGB: "4", apps: "", optimizations: "", price: "0.55"))
      #expect(totals.values.history(.cleaned).isEmpty)
      for i in (1...25).reversed() {
        totals.recordClean(
          bytes: 1_000_000_000, partial: i == 25, now: Date(timeIntervalSince1970: Double(i)))
      }
      totals.recordSessions([run, run])
      let data = PulseTotals(defaults: defaults).values
      #expect(data.history(.apps).count == 1)
      #expect(data.history(.optimized).isEmpty)
      #expect(data.history(.cleaned).count == 20)
      #expect(data.history(.cleaned).first?.date == Date(timeIntervalSince1970: 25))
      #expect(data.history(.cleaned).first?.partial == true)
      #expect(data.estimatedValue == Decimal(1595) / 100)
      #expect(!totals.setStarting(spaceGB: "1", apps: "", optimizations: "", price: "-0.25"))
      #expect(totals.values == data)
      #expect(totals.setStarting(spaceGB: "4", apps: "", optimizations: "", price: "0"))
      #expect(totals.values.estimatedValue == nil)
    }
  }
}
