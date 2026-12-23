import Darwin
import Foundation
import Synchronization
import Testing

@testable import Panel

@Suite struct MoleProcessTests {
  @Test func fixedCommandsReceiveNoInputAndReportBothStreams() async throws {
    let script = try stub(
      """
      if test -t 0 || read -r answer; then exit 99; fi
      if test -n "$MOLE_TEST_NO_AUTH"; then exit 98; fi
      printf '%s\\r\\n' "$*"
      printf '%s\\n' "$TERM $NO_COLOR" >&2
      printf 'finished'
      exit 7
      """)
    defer { try? FileManager.default.removeItem(at: script) }
    for operation in [MoleProcess.Operation.preview, .clean] {
      let messages = Mutex<[String]>([])
      let status = try await MoleProcess.run(executable: script, operation: operation) { line in
        messages.withLock { $0.append(line) }
      }
      #expect(status == 7)
      let command = operation == .preview ? "clean --dry-run" : "clean"
      let lines = messages.withLock { $0 }
      #expect(lines == [command, "dumb 1", "finished"])
    }
  }

  @Test func statusStreamsOnlySnapshotsWithAlertsAndFinderQueriesDisabled() async throws {
    let script = try stub(
      #"""
      [[ $# -eq 5 && "$*" == "status --watch --interval 2s --proc-cpu-alerts=false" ]] || exit 98
      [[ "$MOLE_TEST_NO_AUTH" == 1 ]] || exit 99
      printf '{"sample":1}\r\n'
      printf '{"sample":3}\n' >&2
      printf '{"sample":2}'
      """#)
    defer { try? FileManager.default.removeItem(at: script) }
    let messages = Mutex<[String]>([])
    let status = try await MoleProcess.run(executable: script, operation: .status) { line in
      messages.withLock { $0.append(line) }
    }
    let lines = messages.withLock { $0 }
    #expect(status == 0)
    #expect(lines == [#"{"sample":1}"#, #"{"sample":2}"#])
  }

  @Test func skipsOversizedSnapshotsAndResumesAtTheNextLine() async throws {
    let script = try stub(
      #"""
      printf '"%1048574s"\n' ''
      printf '"%1048575s"\n' ''
      printf '{"ready":true}\n'
      """#)
    defer { try? FileManager.default.removeItem(at: script) }
    let sizes = Mutex<[Int]>([])
    let status = try await MoleProcess.run(executable: script, operation: .status) { line in
      sizes.withLock { $0.append(line.utf8.count) }
    }
    let lengths = sizes.withLock { $0 }
    #expect(status == 0)
    #expect(lengths == [1 << 20, 14])
  }

  @Test func longReportsKeepMultibyteCharactersIntact() async throws {
    let script = try stub(
      """
      printf '%65535s' ''
      printf '🥇done\\n'
      """)
    defer { try? FileManager.default.removeItem(at: script) }
    let messages = Mutex<[String]>([])
    let status = try await MoleProcess.run(executable: script, operation: .preview) { line in
      messages.withLock { $0.append(line) }
    }
    let lines = messages.withLock { $0 }
    #expect(status == 0)
    #expect(lines.count == 2)
    #expect(lines.joined() == String(repeating: " ", count: 65535) + "🥇done")
  }

  @Test func missingExecutableFailsBeforeReportingSuccess() async {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    await #expect(throws: POSIXError.self) {
      try await MoleProcess.run(executable: path, operation: .preview) { _ in }
    }
  }

  @Test(arguments: [MoleProcess.Operation.preview, .status])
  func cancellingStopsIsolatedHelpersEvenIfTheyIgnoreTermination(_ operation: MoleProcess.Operation)
    async throws
  {
    let script = try stub(
      """
      trap '' TERM
      /bin/sleep 10 &
      helper=$!
      echo "$$ $helper"
      wait "$helper"
      """)
    defer { try? FileManager.default.removeItem(at: script) }
    let pids = Mutex<[pid_t]>([])
    let task = Task {
      try await MoleProcess.run(executable: script, operation: operation) { line in
        pids.withLock { $0 = line.split(separator: " ").compactMap { pid_t($0) } }
      }
    }
    defer { task.cancel() }
    for _ in 0..<200 {
      if pids.withLock({ $0.count == 2 }) { break }
      try await Task.sleep(for: .milliseconds(10))
    }
    let children = pids.withLock { $0 }
    try #require(children.count == 2)
    #expect(getpgid(children[0]) == children[0])
    #expect(getpgid(children[1]) == children[0])
    #expect(children[0] != getpgrp())
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    for _ in 0..<100 {
      if getpgid(children[1]) == -1 { break }
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(getpgid(children[0]) == -1)
    #expect(getpgid(children[1]) == -1)
  }

  private func stub(_ contents: String) throws -> URL {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent("Panel CLI \(UUID())")
    try ("#!/bin/bash\n" + contents + "\n").write(to: path, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path.path)
    return path
  }
}
