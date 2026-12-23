import Combine
import Foundation

struct MoleInstallation: Sendable, Equatable {
  let url: URL
  private let inode: UInt64
  private let modified: Date

  init?(_ executable: URL) {
    let file = executable.resolvingSymlinksInPath()
    guard FileManager.default.isExecutableFile(atPath: file.path),
      let info = try? FileManager.default.attributesOfItem(atPath: file.path),
      info[.type] as? FileAttributeType == .typeRegular,
      let number = info[.systemFileNumber] as? NSNumber,
      let date = info[.modificationDate] as? Date
    else { return nil }
    url = file
    inode = number.uint64Value
    modified = date
  }

  static func find() -> MoleInstallation? {
    let home = FileManager.default.homeDirectoryForCurrentUser
    for file in [
      URL(fileURLWithPath: "/opt/homebrew/bin/mole"), URL(fileURLWithPath: "/usr/local/bin/mole"),
      home.appendingPathComponent(".local/bin/mole"), MoleInstaller.executableURL,
    ] {
      if let installation = MoleInstallation(file) { return installation }
    }
    return nil
  }
}

@MainActor
final class CleanModel: ObservableObject {
  var onFinished: (MoleReport.Summary) -> Void = { _ in }
  enum Phase: Equatable {
    case idle, missing, installing, scanning, cleaning, stopping
    case reviewed(MoleReport.Summary)
    case finished(MoleReport.Summary)
    case failed(String)
  }

  typealias Runner =
    @Sendable (
      URL, MoleProcess.Operation, @escaping @Sendable (String) -> Void
    ) async throws -> Int32

  @Published private(set) var phase = Phase.idle
  @Published private(set) var activity = ""
  @Published private(set) var setupMessage: String?
  private(set) var report = MoleReport()
  private(set) var files = [String]()
  private(set) var job: Task<Void, Never>?
  private let locate: () -> MoleInstallation?
  private let run: Runner
  private let installCLI: @Sendable () async throws -> Void
  private var reviewed: MoleInstallation?

  init(
    locate: @escaping () -> MoleInstallation? = MoleInstallation.find,
    install: @escaping @Sendable () async throws -> Void = MoleInstaller.install,
    run: @escaping Runner = MoleProcess.run
  ) {
    self.locate = locate
    self.installCLI = install
    self.run = run
  }

  var busy: Bool { job != nil }

  func refreshAvailability() {
    guard !busy else { return }
    let current = locate()
    if current == nil {
      guard phase != .missing else { return }
      if case .finished = phase { return }
      unavailable()
    } else if phase == .missing {
      reset()
    } else if let reviewed, reviewed != current {
      invalidatePreview()
    }
  }

  func install() {
    guard !busy, phase == .missing else { return }
    guard locate() == nil else {
      reset()
      return
    }
    setupMessage = nil
    phase = .installing
    job = Task {
      defer { job = nil }
      do {
        try await installCLI()
        guard locate() != nil else {
          unavailable("Couldn’t find Mole after installation. Try again.")
          return
        }
        phase = .idle
      } catch {
        if locate() != nil {
          phase = .idle
        } else {
          unavailable(Task.isCancelled ? nil : error.localizedDescription)
        }
      }
    }
  }

  private func discardReview() {
    reviewed = nil
    report = MoleReport()
    activity = ""
    files = []
    setupMessage = nil
  }

  private func unavailable(_ message: String? = nil) {
    discardReview()
    setupMessage = message
    phase = .missing
  }

  private func invalidatePreview() {
    discardReview()
    phase = .failed("Mole changed since the scan. Scan again to review the new results.")
  }

  func scan() {
    guard !busy else { return }
    discardReview()
    guard let installation = locate() else {
      unavailable()
      return
    }
    start(.preview, with: installation)
  }

  func clean(confirmation: String) {
    guard !busy, confirmation == "CLEAN", case .reviewed(let summary) = phase,
      !summary.empty, let reviewed
    else { return }
    // vx-bot/NOTE: Never carry a preview across a CLI update or a different
    // installation, even if the Homebrew symlink itself hasn't changed.
    guard let current = locate() else {
      unavailable()
      return
    }
    guard current == reviewed else {
      invalidatePreview()
      return
    }
    discardReview()
    start(.clean, with: reviewed)
  }

  func stop() {
    guard let job else { return }
    phase = .stopping
    job.cancel()
  }

  func reset() {
    guard !busy else { return }
    discardReview()
    phase = locate() == nil ? .missing : .idle
  }

  private func start(_ operation: MoleProcess.Operation, with installation: MoleInstallation) {
    let preview = operation == .preview
    let started = Date()
    phase = preview ? .scanning : .cleaning
    job = Task {
      defer { job = nil }
      let (lines, writer) = AsyncStream<String>.makeStream(bufferingPolicy: .bufferingNewest(512))
      let reader = Task {
        var output = MoleReport()
        for await line in lines {
          output.append(line)
          if let last = output.lines.last, last.hasPrefix("➤ ") {
            activity = String(last.dropFirst(2))
          }
        }
        return output
      }
      let result: Int32
      do {
        try Task.checkCancellation()
        result = try await run(installation.url, operation) { writer.yield($0) }
      } catch {
        writer.finish()
        report = await reader.value
        fail(operation, reason: error.localizedDescription)
        return
      }
      writer.finish()
      report = await reader.value
      guard !Task.isCancelled, result == 0 else {
        fail(operation, reason: "Mole stopped with exit code \(result).")
        return
      }
      guard let summary = report.summary(for: operation) else {
        fail(operation, reason: "Couldn’t verify Mole’s results.")
        return
      }
      if preview {
        if !summary.empty {
          files = await report.previewFiles(since: started)
          guard !Task.isCancelled else {
            fail(operation, reason: "")
            return
          }
          reviewed = installation
        }
        guard let current = locate() else {
          unavailable()
          return
        }
        guard current == installation else {
          invalidatePreview()
          return
        }
        phase = .reviewed(summary)
      } else {
        phase = .finished(summary)
        onFinished(summary)
      }
    }
  }

  private func fail(_ operation: MoleProcess.Operation, reason: String) {
    let preview = operation == .preview
    guard locate() != nil else {
      unavailable(preview ? nil : "Cleanup stopped. Some files may already have been removed.")
      return
    }
    let message = Task.isCancelled ? (preview ? "Scan stopped." : "Cleanup stopped.") : reason
    phase = .failed(preview ? message : message + " Some files may already have been removed.")
  }
}
