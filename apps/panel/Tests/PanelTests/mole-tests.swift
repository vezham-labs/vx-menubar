import Foundation
import Testing

@testable import Panel

@Suite struct MoleTests {
  @Test(arguments: ["", "\n", "clean\n", "yes\n", "CLEAN more\n", "CLEAN\n"])
  func cleanupRequiresExactConfirmation(reply: String) throws {
    let result = try review(reply: reply)
    #expect(result.status == 0)
    #expect(
      result.calls == (reply == "CLEAN\n" ? ["clean --dry-run", "clean"] : ["clean --dry-run"]))
  }

  @Test func failedPreviewNeverStartsCleanup() throws {
    let result = try review(reply: "CLEAN\n", previewStatus: 7)
    #expect(result.status == 7)
    #expect(result.calls == ["clean --dry-run"])
  }

  // vx-bot/NOTE: Only the review script is copied. Its sibling is always a
  // recorder, so even the affirmative case cannot invoke the installed CLI.
  private func review(reply: String, previewStatus: Int = 0) throws -> (
    status: Int32, calls: [String]
  ) {
    let manager = FileManager.default
    let directory = manager.temporaryDirectory.appendingPathComponent("Panel test \(UUID())")
    try manager.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? manager.removeItem(at: directory) }
    let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(
        "Mac/Resources")
    let script = directory.appendingPathComponent("preview-cleanup.command")
    try manager.copyItem(at: resources.appendingPathComponent(script.lastPathComponent), to: script)
    let recorder = directory.appendingPathComponent("mole.command")
    let stub = """
      #!/bin/bash
      echo "$*" >> "$LOG"
      exit \(previewStatus)
      """
    try stub.write(to: recorder, atomically: true, encoding: .utf8)
    try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: recorder.path)
    let calls = directory.appendingPathComponent("calls")
    let input = Pipe()
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/bash")
    process.arguments = [script.path]
    process.environment = ["LOG": calls.path]
    process.standardInput = input
    process.standardOutput = FileHandle.nullDevice
    try process.run()
    try input.fileHandleForWriting.write(contentsOf: Data(reply.utf8))
    try input.fileHandleForWriting.close()
    process.waitUntilExit()
    let recorded = try String(contentsOf: calls, encoding: .utf8)
    return (process.terminationStatus, recorded.split(separator: "\n").map(String.init))
  }
}
