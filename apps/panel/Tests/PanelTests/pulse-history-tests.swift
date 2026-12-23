import Foundation
import Testing

@testable import Panel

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
