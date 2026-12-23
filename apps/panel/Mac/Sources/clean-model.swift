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
      home.appendingPathComponent(".local/bin/mole"),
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
    case idle, missing, scanning, cleaning, stopping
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
  private(set) var report = MoleReport()
  private(set) var files = [String]()
  private(set) var job: Task<Void, Never>?
  private let locate: () -> MoleInstallation?
  private let run: Runner
  private var reviewed: MoleInstallation?

  init(
    locate: @escaping () -> MoleInstallation? = MoleInstallation.find,
    run: @escaping Runner = MoleProcess.run
  ) {
    self.locate = locate
    self.run = run
  }

  var busy: Bool { job != nil }

  func scan() {
    guard !busy else { return }
    reset()
    guard let installation = locate() else {
      phase = .missing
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
    guard locate() == reviewed else {
      reset()
      phase = .failed("Mole changed since the scan. Scan again to review the new results.")
      return
    }
    reset()
    start(.clean, with: reviewed)
  }

  func stop() {
    guard let job else { return }
    phase = .stopping
    job.cancel()
  }

  func reset() {
    guard !busy else { return }
    reviewed = nil
    report = MoleReport()
    activity = ""
    files = []
    phase = .idle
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
        phase = .reviewed(summary)
      } else {
        phase = .finished(summary)
        onFinished(summary)
      }
    }
  }

  private func fail(_ operation: MoleProcess.Operation, reason: String) {
    let preview = operation == .preview
    let message = Task.isCancelled ? (preview ? "Scan stopped." : "Cleanup stopped.") : reason
    phase = .failed(preview ? message : message + " Some files may already have been removed.")
  }
}
