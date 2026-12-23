import Foundation
import Testing

@testable import Panel

private let appRun = """
  {"command":"uninstall","run_id":"20250101110000-222-14-42","ended_at":"2025-01-01 11:00:01",
   "attribution":"run","items":2,"failed_tasks":0,"actions":{"failed":0,"removed":8,"trashed":3}}
  """
private let taskRun = """
  {"command":"optimize","run_id":"20250101110000-222-14-43","ended_at":"2025-01-01 11:00:01",
   "attribution":"run","items":3,"failed_tasks":0,"actions":{"failed":0,"rebuilt":3}}
  """

private func history(_ sessions: [String]) async throws -> PulseSessionCounts {
  let json = "{\"sessions\":[\(sessions.joined(separator: ","))]}"
  let result = await PulseSessionCounts.load(executable: URL(fileURLWithPath: "/fixture/mole")) {
    _, _, output in
    output(json)
    return 0
  }
  return try #require(result)
}

@Suite struct PulseHistoryTests {
  private func summary(_ json: String, status: Int32 = 0) async -> PulseSessionCounts? {
    await PulseSessionCounts.load(executable: URL(fileURLWithPath: "/fixture/mole")) {
      _, operation, output in
      #expect(operation == .history)
      for line in json.components(separatedBy: "\n") { output(line) }
      return status
    }
  }

  @Test func countsSessionsRatherThanItemsOrDeletions() async {
    let counts = await summary(
      """
      {
        "sessions": [
          {"command": "clean", "items": 42},
          {"command": "uninstall", "items": 9},
          {"command": "optimize", "failed_tasks": 1},
          {"command": "clean", "size": "1 GB"},
          {"command": "purge"}
        ],
        "deletions": [{"path": "/fixture/ignored", "command": "clean"}]
      }
      """)
    #expect(counts == PulseSessionCounts(clean: 2, uninstall: 1, optimize: 1, other: 1))
  }

  @Test func emptyHistoryDiffersFromFailure() async {
    let empty = #"{"sessions":[]}"#
    #expect(await summary(empty) == PulseSessionCounts())
    #expect(await summary(empty, status: 1) == nil)
    #expect(await summary(#"{"sessions":[{}]}"#) == nil)
    #expect(await summary("{}") == nil)
  }

  @Test func rejectsResponsesExceedingBounds() async {
    let rows = Array(repeating: #"{"command":"clean"}"#, count: 21).joined(separator: ",")
    #expect(await summary("{\"sessions\":[\(rows)]}") == nil)
    #expect(await summary(String(repeating: " ", count: 131_073) + #"{"sessions":[]}"#) == nil)
  }
}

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
      for size in ["500 B", "25 KB", "1.5 MB", "1.00 GB", "0.25 TB"] {
        totals.recordClean(.init(space: size, items: "3 items", empty: false))
      }
      let stored = PulseTotals(defaults: defaults)
      #expect(stored.values == totals.values)
      #expect(stored.values.total == 251_001_525_500)
      #expect(!stored.values.partial)
      #expect(!stored.values.hasStartingValues)
      #expect(stored.values.apps == nil && stored.values.optimizations == nil)
    }
  }

  @Test func ignoresEmptyAndUnrecognizedSizesAndPreservesPartialMeasurements() throws {
    try withTotals { totals, defaults in
      totals.recordClean(.nothing)
      totals.recordClean(.init(space: "12 GB", items: nil, empty: true))
      for size in ["12", "-10 MB", "NaN GB", "1 MB unknown", "999999999999999 TB"] {
        totals.recordClean(.init(space: size, items: nil, empty: false))
      }
      #expect(totals.values == PulseTotals.Values())
      totals.recordClean(.init(space: "Partially measured", items: "1 item", empty: false))
      #expect(totals.values.partial && totals.values.cleaned == 0)
      totals.recordClean(.init(space: "2.5 MB+", items: "1 item", empty: false))
      totals.recordClean(.init(space: "10 KB", items: nil, empty: false))
      let stored = PulseTotals(defaults: defaults)
      #expect(stored.values.partial && stored.values.cleaned == 2_510_000)
    }
  }

  @Test func startingValuesCanBeReplacedAndClearedWithoutChangingPanelHistory() throws {
    try withTotals { totals, defaults in
      totals.recordClean(.init(space: "1 GB", items: "4 items", empty: false))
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

  @Test func verifiedItemsAccumulateOnceAcrossOverlapsAndRelaunches() async throws {
    let first = try await history([appRun])
    let both = try await history([taskRun, appRun])
    let duplicate = try await history([
      appRun, appRun.replacingOccurrences(of: #""items":2"#, with: #""items":7"#),
    ])
    try withTotals { totals, defaults in
      totals.recordSessions(duplicate)
      #expect(totals.values.apps == nil)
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

  @Test func incompleteFailedAmbiguousAndDryRunsNeverIncreaseTotals() async throws {
    let invalid = [
      ("uninstall", "uninstall-dry-run"),
      (#""attribution":"run""#, #""attribution":"ambiguous""#),
      (#""attribution":"run""#, #""attribution":"command""#),
      ("2025-01-01 11:00:01", ""),
      ("2025-01-01 11:00:01", "2025-02-31 11:00:01"),
      ("20250101110000-222-14-42", "/fixture/ignored"),
      ("20250101110000-222-14-42", ""),
      (#""failed_tasks":0"#, #""failed_tasks":1"#),
      (#""failed":0"#, #""failed":1"#),
      (#""items":2"#, #""items":15"#),
      (#""items":2"#, #""items":0"#),
      ("failed_tasks", "missing"),
    ]
    for (original, changed) in invalid {
      let data = try await history([
        appRun.replacingOccurrences(of: original, with: changed), taskRun,
      ])
      #expect(data.verified.count == 1)
      #expect(data.verified.first?.kind == .optimize)
    }
    let empty = try await history([taskRun.replacingOccurrences(of: "rebuilt", with: "missing")])
    #expect(empty.verified.isEmpty)
  }

  @Test func manualCountsExcludeEarlierRunsOnlyForEditedFields() async throws {
    let data = try await history([appRun, taskRun])
    let later = appRun.replacingOccurrences(of: "-14-42", with: "-14-44")
      .replacingOccurrences(of: "11:00:01", with: "11:00:03")
    let next = try await history([later, appRun, taskRun])
    let cutoff = try #require(data.verified.first?.ended)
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
      func rows(_ i: Int) -> PulseSessionCounts {
        let date = Date(timeIntervalSince1970: Double(i))
        return PulseSessionCounts(verified: [
          .init(id: String(i), kind: .optimize, items: 1, ended: date)
        ])
      }
      for i in 1...130 { totals.recordSessions(rows(i)) }
      let stored = PulseTotals(defaults: defaults)
      stored.recordSessions(rows(1))
      stored.recordSessions(rows(131), now: Date(timeIntervalSince1970: 130))
      #expect(stored.values.optimizations == 130)
      #expect((stored.values.ledger?.seen.count ?? 0) == 128)
    }
  }
}
