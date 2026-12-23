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

private func history(_ sessions: [String]) async throws -> CleanSessionCounts {
  let json = "{\"sessions\":[\(sessions.joined(separator: ","))]}"
  let result = await CleanSessionCounts.load(executable: URL(fileURLWithPath: "/fixture/mole")) {
    _, _, output in
    output(json)
    return 0
  }
  return try #require(result)
}

@Suite struct CleanHistoryTests {
  private func summary(_ json: String, status: Int32 = 0) async -> CleanSessionCounts? {
    await CleanSessionCounts.load(executable: URL(fileURLWithPath: "/fixture/mole")) {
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
    #expect(counts == CleanSessionCounts(clean: 2, uninstall: 1, optimize: 1, other: 1))
  }

  @Test func emptyHistoryDiffersFromFailure() async {
    let empty = #"{"sessions":[]}"#
    #expect(await summary(empty) == CleanSessionCounts())
    #expect(await summary(empty, status: 1) == nil)
    #expect(await summary(#"{"sessions":[{}]}"#) == nil)
    #expect(await summary("{}") == nil)
  }

  @Test func rejectsResponsesExceedingBounds() async {
    let rows = Array(repeating: #"{"command":"clean"}"#, count: 21).joined(separator: ",")
    #expect(await summary("{\"sessions\":[\(rows)]}") == nil)
    #expect(await summary(String(repeating: " ", count: 131_073) + #"{"sessions":[]}"#) == nil)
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

  @Test func rejectsDuplicateIdentifiersInASingleResponse() async throws {
    let duplicate = try await history([
      appRun, appRun.replacingOccurrences(of: #""items":2"#, with: #""items":7"#),
    ])
    #expect(duplicate.verified.isEmpty)
    let runs = try await history([appRun, taskRun])
    #expect(runs.verified.map(\.kind) == [.uninstall, .optimize])
    #expect(runs.verified.map(\.items) == [2, 3])
  }

  @Test func convertsReportedDecimalUnitsAndPreservesPartialMeasurements() throws {
    typealias Summary = MoleReport.Summary
    #expect(Summary.nothing.cleanedSpace == nil)
    #expect(Summary(space: "12 GB", items: nil, empty: true).cleanedSpace == nil)
    for size in ["12", "-10 MB", "NaN GB", "1 MB unknown", "999999999999999 TB"] {
      #expect(Summary(space: size, items: nil, empty: false).cleanedSpace == nil)
    }
    for (size, bytes) in [
      ("500 B", 500), ("25 KB", 25_000), ("1.5 MB", 1_500_000),
      ("1.00 GB", 1_000_000_000), ("0.25 TB", 250_000_000_000),
    ] {
      let amount = try #require(Summary(space: size, items: "3 items", empty: false).cleanedSpace)
      #expect(amount.bytes == UInt64(bytes) && !amount.partial)
    }
    let unknown = try #require(
      Summary(space: "Partially measured", items: "1 item", empty: false).cleanedSpace)
    #expect(unknown.bytes == 0 && unknown.partial)
    let some = try #require(Summary(space: "2.5 MB+", items: nil, empty: false).cleanedSpace)
    #expect(some.bytes == 2_500_000 && some.partial)
  }
}
