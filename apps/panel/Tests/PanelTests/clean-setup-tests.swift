import Foundation
import Synchronization
import Testing

@testable import Panel

@Suite @MainActor struct CleanSetupTests {
  private static let preview = [
    "======", "Dry run complete - no changes made", "Potential space: 120MB · 3 items", "======",
  ]

  private func withLauncher(_ test: (URL) async throws -> Void) async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    try await test(root.appending(path: "mole"))
  }

  private nonisolated static func putLauncher(_ url: URL) throws {
    try Data("#!/bin/sh\nexit 7\n".utf8).write(to: url, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
  }

  @Test func firstUseAndReinstallAlwaysRequireExplicitAction() async throws {
    try await withLauncher { url in
      let installs = Mutex(0)
      let clean = CleanModel(
        locate: { MoleInstallation(url) },
        install: {
          installs.withLock { $0 += 1 }
          try Self.putLauncher(url)
        },
        run: { _, _, _ in
          Issue.record("Installation must not scan or clean")
          return 1
        })
      clean.refreshAvailability()
      clean.scan()
      #expect(clean.phase == .missing && !clean.busy)
      #expect(installs.withLock { $0 } == 0)
      clean.install()
      clean.install()
      #expect(clean.phase == .installing)
      await clean.job?.value
      #expect(clean.phase == .idle && installs.withLock { $0 } == 1)
      try FileManager.default.removeItem(at: url)
      clean.refreshAvailability()
      #expect(clean.phase == .missing && installs.withLock { $0 } == 1)
      clean.install()
      await clean.job?.value
      #expect(clean.phase == .idle && installs.withLock { $0 } == 2)
    }
  }

  @Test func removalAndReplacementDiscardAnExistingPreview() async throws {
    try await withLauncher { url in
      let preview = Self.preview
      try Self.putLauncher(url)
      let clean = CleanModel(
        locate: { MoleInstallation(url) },
        install: { Issue.record("Unexpected reinstall") },
        run: { _, operation, emit in
          #expect(operation == .preview)
          preview.forEach(emit)
          return 0
        })
      clean.scan()
      await clean.job?.value
      guard case .reviewed = clean.phase else {
        Issue.record("Missing preview")
        return
      }
      try FileManager.default.removeItem(at: url)
      clean.clean(confirmation: "CLEAN")
      #expect(clean.phase == .missing && clean.report.lines.isEmpty && clean.files.isEmpty)
      try Self.putLauncher(url)
      clean.refreshAvailability()
      #expect(clean.phase == .idle)
      clean.clean(confirmation: "CLEAN")
      #expect(!clean.busy)
      clean.scan()
      await clean.job?.value
      try Self.putLauncher(url)
      clean.refreshAvailability()
      guard case .failed = clean.phase else {
        Issue.record("Replaced launcher accepted")
        return
      }
      #expect(clean.report.lines.isEmpty)
      clean.clean(confirmation: "CLEAN")
      #expect(!clean.busy)
    }
  }

  @Test func removalDuringScanNeverProducesAUsableReview() async throws {
    try await withLauncher { url in
      try Self.putLauncher(url)
      let preview = Self.preview
      let clean = CleanModel(
        locate: { MoleInstallation(url) },
        run: { _, operation, emit in
          #expect(operation == .preview)
          try FileManager.default.removeItem(at: url)
          preview.forEach(emit)
          return 0
        })
      clean.scan()
      await clean.job?.value
      #expect(clean.phase == .missing && clean.report.lines.isEmpty && clean.files.isEmpty)
      clean.clean(confirmation: "CLEAN")
      #expect(!clean.busy)
    }
  }

  @Test func failedSetupIsRetryableAndExternalInstallTakesPrecedence() async throws {
    try await withLauncher { url in
      let attempts = Mutex(0)
      let clean = CleanModel(
        locate: { MoleInstallation(url) },
        install: {
          attempts.withLock { $0 += 1 }
          throw MoleInstaller.Failure.checksum
        })
      clean.refreshAvailability()
      clean.install()
      await clean.job?.value
      #expect(clean.phase == .missing && clean.setupMessage != nil)
      try Self.putLauncher(url)
      clean.install()
      #expect(clean.phase == .idle && clean.setupMessage == nil && !clean.busy)
      #expect(attempts.withLock { $0 } == 1)
    }
  }

  @Test func cancellingSetupNeverStartsAScan() async {
    let clean = CleanModel(
      locate: { nil },
      install: {
        try await Task.sleep(for: .seconds(5))
      })
    clean.refreshAvailability()
    clean.install()
    clean.stop()
    await clean.job?.value
    #expect(clean.phase == .missing && clean.setupMessage == nil && !clean.busy)
  }
}
