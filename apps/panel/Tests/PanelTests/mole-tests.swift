import Foundation
import Synchronization
import Testing

@testable import Panel

@Suite @MainActor struct MoleTests {
  private static let preview = [
    "➤ User caches", "==================================",
    "Dry run complete - no changes made", "Potential space: 1.21GB+ · 40 items",
    "==================================",
  ]

  private func instance() throws -> MoleInstallation {
    try #require(MoleInstallation(URL(fileURLWithPath: "/usr/bin/true")))
  }

  @Test func cleanupRequiresCompletedPreviewAndExactConfirmation() async throws {
    let binary = try instance()
    let calls = Mutex<[MoleProcess.Operation]>([])
    let preview = Self.preview
    let clean = CleanModel(
      locate: { binary },
      run: { _, operation, emit in
        calls.withLock { $0.append(operation) }
        let lines =
          operation == .preview
          ? preview
          : [
            "======", "Cleanup complete", "Removed: 950.0MB · 38 items", "======",
          ]
        for line in lines { emit(line) }
        return 0
      })
    clean.clean(confirmation: "CLEAN")
    clean.scan()
    clean.scan()
    clean.clean(confirmation: "CLEAN")
    await clean.job?.value
    #expect(clean.phase == .reviewed(.init(space: "1.21 GB+", items: "40 items", empty: false)))
    for input in ["", "clean", "yes", " CLEAN", "CLEAN other", "CLEAN\n"] {
      clean.clean(confirmation: input)
    }
    #expect(calls.withLock { $0 } == [.preview])
    clean.clean(confirmation: "CLEAN")
    clean.clean(confirmation: "CLEAN")
    await clean.job?.value
    #expect(clean.phase == .finished(.init(space: "950.0 MB", items: "38 items", empty: false)))
    clean.clean(confirmation: "CLEAN")
    #expect(calls.withLock { $0 } == [.preview, .clean])
    #expect(!clean.busy)
  }

  @Test func incompleteAndFailedScansCannotAuthorizeDeletion() async throws {
    let binary = try instance()
    let invalid: [(Int32, [String])] = [
      (7, Self.preview), (0, Array(Self.preview.dropLast())),
      (0, ["=====", "Dry run incomplete", "Potential space: 4GB", "====="]),
      (0, ["=====", "Cleanup complete", "Removed: 42MB", "====="]),
      (0, ["=====", "Test mode complete", "Potential space: 1GB", "====="]),
      (0, ["=====", "Dry run complete - no changes made", "Potential space: unknown", "====="]),
    ]
    for (status, lines) in invalid {
      let clean = CleanModel(
        locate: { binary },
        run: { _, operation, emit in
          #expect(operation == .preview)
          for line in lines { emit(line) }
          return status
        })
      clean.scan()
      await clean.job?.value
      if case .failed = clean.phase {} else { Issue.record("Invalid scan accepted") }
      clean.clean(confirmation: "CLEAN")
      #expect(!clean.busy)
    }
  }

  @Test func missingOrReplacedMoleRequiresAnotherScan() async throws {
    let binary = try instance()
    var current: MoleInstallation?
    let preview = Self.preview
    let clean = CleanModel(
      locate: { current },
      run: { _, operation, emit in
        #expect(operation == .preview)
        for line in preview { emit(line) }
        return 0
      })
    clean.scan()
    #expect(clean.phase == .missing)
    current = binary
    clean.scan()
    await clean.job?.value
    current = MoleInstallation(URL(fileURLWithPath: "/bin/echo"))
    clean.clean(confirmation: "CLEAN")
    if case .failed = clean.phase {} else { Issue.record("Mole changed after review") }
    #expect(!clean.busy)
    #expect(clean.report.lines.isEmpty)
  }

  @Test func clearingOrFindingNothingRevokesCleanup() async throws {
    let binary = try instance()
    let blank = [
      "=====", "Dry run complete - no changes made",
      "No additional reclaimable space detected.", "=====",
    ]
    for lines in [Self.preview, blank] {
      let clean = CleanModel(
        locate: { binary },
        run: { _, operation, emit in
          #expect(operation == .preview)
          for line in lines { emit(line) }
          return 0
        })
      clean.scan()
      await clean.job?.value
      if lines == blank {
        #expect(clean.phase == .reviewed(.nothing))
      } else {
        clean.reset()
        #expect(clean.phase == .idle)
        #expect(clean.report.lines.isEmpty)
        #expect(clean.files.isEmpty)
      }
      clean.clean(confirmation: "CLEAN")
      #expect(!clean.busy)
    }
  }

  @Test func cancellationDiscardsEvenACompleteSummary() async throws {
    let binary = try instance()
    let preview = Self.preview
    let clean = CleanModel(
      locate: { binary },
      run: { _, operation, emit in
        #expect(operation == .preview)
        for line in preview { emit(line) }
        try? await Task.sleep(for: .seconds(5))
        return 0
      })
    clean.scan()
    clean.stop()
    await clean.job?.value
    #expect(clean.phase == .failed("Scan stopped."))
    clean.clean(confirmation: "CLEAN")
    #expect(!clean.busy)
  }

  @Test func reportRecognizesEmptyAndPartialResultsWithTerminalColors() {
    var report = MoleReport()
    for line in [
      "=====", "\u{1b}[34mDry run complete - no changes made\u{1b}[0m",
      "No significant reclaimable space detected, system already clean.", "=====",
    ] { report.append(line) }
    #expect(report.summary(for: .preview) == .nothing)
    report.append("=====")
    report.append("Cleanup complete")
    report.append("Removed: Partially measured · 1 item")
    report.append("=====")
    #expect(report.summary(for: .preview) == nil)
    #expect(
      report.summary(for: .clean)
        == .init(space: "Partially measured", items: "1 item", empty: false))
  }

  @Test func onlyReadsCurrentMoleListFromFixedLocation() async throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let folder = home.appendingPathComponent(".config/mole")
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: home) }
    let list = folder.appendingPathComponent("clean-list.txt")
    let data = "# Mole Cleanup Preview - test\n=== Caches ===\n\(home.path)/Cache  # 20KB\n"
    try data.write(to: list, atomically: true, encoding: .utf8)
    var report = MoleReport()
    report.append("Detailed file list: /tmp/wrong-path")
    #expect(await report.previewFiles(since: .distantPast, home: home).isEmpty)
    report.append("Detailed file list: \(list.path)")
    #expect(
      await report.previewFiles(since: Date().addingTimeInterval(-10), home: home) == [
        "~/Cache  # 20KB"
      ])
    #expect(await report.previewFiles(since: .distantFuture, home: home).isEmpty)
    let other = folder.appendingPathComponent("other")
    try fm.moveItem(at: list, to: other)
    try fm.createSymbolicLink(at: list, withDestinationURL: other)
    #expect(await report.previewFiles(since: .distantPast, home: home).isEmpty)
  }
}
