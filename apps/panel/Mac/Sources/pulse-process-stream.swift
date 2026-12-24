import Darwin
import Foundation
import Synchronization

// vx-bot/NOTE: One reader belongs to one open Pulse menu. Reusing macOS top
// amortizes its first sample and shares a sample across memory, CPU and power.
final class PulseProcessStream: Sendable {
  private final class Storage: Sendable {
    let latest = Mutex<PulseProcessSystem?>(nil)
  }

  // A busy system can delay top beyond the four-second freshness limit.
  // Let a late report finish before restarting. Never extend a reading's life.
  private static let stallTimeout = DispatchTimeInterval.seconds(10)
  private let storage = Storage()
  private let task: Task<Void, Never>

  init() {
    task = Task.detached(priority: .medium) { [storage] in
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
      "-stats", "pid,uid,mem,cpu,power",
    ]
    process.environment = ["LC_ALL": "C"]
    // Match normal application priority while Pulse is visible. At utility
    // priority the report can starve behind builds and lose protected rows.
    process.qualityOfService = .default
    process.standardInput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    let pipe = Pipe()
    process.standardOutput = pipe
    let reader = pipe.fileHandleForReading
    let fd = reader.fileDescriptor
    guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { return }
    try Task.checkCancellation()
    var started = Date.now
    try process.run()

    // vx-bot/NOTE: Sleep between reports. Only the pipe's read source touches
    // its descriptor, including closing it after the last event has finished.
    let queue = DispatchQueue(label: "app.vezham.panel.process-stream", qos: .default)
    let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
    let timeout = DispatchSource.makeTimerSource(queue: queue)
    let (chunks, writer) = AsyncStream<Data>.makeStream(bufferingPolicy: .bufferingOldest(8))
    source.setEventHandler {
      var data = Data(count: 32_768)
      let count = data.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
      if count > 0 {
        data.count = count
        // A lost chunk invalidates the entire stream, not just one row.
        if case .dropped = writer.yield(data) { writer.finish() }
      } else if count == 0 || (errno != EAGAIN && errno != EINTR) {
        writer.finish()
      }
    }
    source.setCancelHandler { try? reader.close() }
    timeout.setEventHandler { writer.finish() }
    timeout.schedule(deadline: .now() + stallTimeout)
    timeout.activate()
    source.activate()
    defer {
      source.cancel()
      timeout.cancel()
      if process.isRunning { process.terminate() }
    }

    var frames = Frames()
    var includeRates = false
    for await chunk in chunks {
      try Task.checkCancellation()
      for data in frames.append(chunk) {
        let received = Date.now
        guard
          let report = PulseProcessSystem.parse(data, started: started, includeRates: includeRates)
        else { continue }
        storage.latest.withLock { $0 = report }
        // Only accept processes already alive before the measurement.
        started = received
        timeout.schedule(deadline: .now() + stallTimeout)
        includeRates = true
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
        let slice = data[offset..<end]
        offset = end
        guard newline != nil else {
          partial.append(slice)
          break
        }
        let line: Data
        if partial.isEmpty {
          line = slice
        } else {
          partial.append(slice)
          line = partial
          partial = Data()
        }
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
          readingRows = fields == ["PID", "UID", "MEM", "%CPU", "POWER"]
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
