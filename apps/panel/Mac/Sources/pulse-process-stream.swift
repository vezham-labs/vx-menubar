import Darwin
import Foundation
import Synchronization

// vx-bot/NOTE: One reader belongs to one open Pulse menu. Reusing macOS top
// amortizes its first sample and lets memory and CPU share a measurement.
final class PulseProcessStream: Sendable {
  private final class Storage: Sendable {
    let latest = Mutex<PulseProcessSystem?>(nil)
  }

  private let storage = Storage()
  private let task: Task<Void, Never>

  init() {
    task = Task.detached(priority: .utility) { [storage] in
      while !Task.isCancelled {
        try? await Self.read(into: storage)
        if Task.isCancelled { return }
        try? await Task.sleep(for: .seconds(2))
      }
    }
  }

  deinit { task.cancel() }

  func current() -> PulseProcessSystem? {
    storage.latest.withLock { $0 }
  }

  private static func read(into storage: Storage) async throws {
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/top")
    process.arguments = [
      "-F", "-R", "-l", "0", "-s", "1", "-n", String(Frames.limit), "-o", "mem",
      "-stats", "pid,uid,mem,cpu",
    ]
    process.environment = ["LC_ALL": "C"]
    process.qualityOfService = .background
    process.standardInput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    let pipe = Pipe()
    process.standardOutput = pipe
    let reader = pipe.fileHandleForReading
    defer { try? reader.close() }
    guard fcntl(reader.fileDescriptor, F_SETFL, O_NONBLOCK) == 0 else { return }
    var frames = Frames()
    var bytes = [UInt8](repeating: 0, count: 32_768)
    var started = Date.now
    var lastFrame = ContinuousClock.now
    var includeCPU = false
    try Task.checkCancellation()
    try process.run()
    defer { if process.isRunning { process.terminate() } }

    while ContinuousClock.now - lastFrame < .seconds(5) {
      try Task.checkCancellation()
      let count = Darwin.read(reader.fileDescriptor, &bytes, bytes.count)
      if count > 0 {
        for data in frames.append(Data(bytes.prefix(count))) {
          let received = Date.now
          guard
            let report = PulseProcessSystem.parse(data, started: started, includeCPU: includeCPU)
          else { continue }
          storage.latest.withLock { $0 = report }
          // Only accept processes already alive before the measurement.
          started = received
          lastFrame = .now
          includeCPU = true
        }
      } else {
        guard count < 0, errno == EAGAIN || errno == EINTR else { return }
        try await Task.sleep(for: .milliseconds(80))
      }
    }
  }

  struct Frames {
    static let limit = 4_096
    private static let maximumBytes = 262_144
    private var partial = Data()
    private var report = Data()
    private var remaining = 0
    private var readingRows = false

    // A pipe read may split a row or span reports. Publish on the final row
    // instead of waiting another second for the next Processes header.
    mutating func append(_ data: Data) -> [Data] {
      var complete = [Data]()
      var offset = data.startIndex
      while offset < data.endIndex {
        let newline = data[offset...].firstIndex(of: 10)
        let end = newline.map { $0 + 1 } ?? data.endIndex
        guard partial.count + report.count + end - offset <= Self.maximumBytes else {
          self = Self()
          offset = end
          continue
        }
        partial.append(data[offset..<end])
        offset = end
        guard newline != nil else { break }
        let line = partial
        partial = Data()
        if line.starts(with: "Processes:".utf8) {
          report = Data()
          remaining = 0
          readingRows = false
          let fields = String(decoding: line, as: UTF8.self).split(whereSeparator: \.isWhitespace)
          guard fields.count >= 3, fields[2] == "total,", let count = Int(fields[1]), count > 0
          else { continue }
          remaining = min(count, Self.limit)
          report = line
          continue
        }
        guard remaining > 0 else { continue }
        report.append(line)
        if !readingRows {
          let fields = String(decoding: line, as: UTF8.self).split(whereSeparator: \.isWhitespace)
          readingRows = fields == ["PID", "UID", "MEM", "%CPU"]
        } else if line.contains(where: { $0 > 32 }) {
          remaining -= 1
          if remaining == 0 {
            complete.append(report)
            report = Data()
          }
        }
      }
      return complete
    }
  }
}
