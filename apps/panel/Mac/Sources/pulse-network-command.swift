import Darwin
import Foundation

enum PulseNetworkCommand: Sendable {
  case counters
  case quality

  private var tool: String {
    switch self {
    case .counters: "/usr/bin/nettop"
    case .quality: "/usr/bin/networkQuality"
    }
  }

  var arguments: [String] {
    switch self {
    case .counters: ["-n", "-P", "-x", "-t", "external", "-L", "1", "-J", "bytes_in,bytes_out"]
    case .quality: ["-M", "20", "-c"]
    }
  }

  @concurrent func read() async throws -> Data {
    try Task.checkCancellation()
    let process = Process()
    let pipe = Pipe()
    let reader = pipe.fileHandleForReading
    defer { try? reader.close() }
    guard fcntl(reader.fileDescriptor, F_SETFL, O_NONBLOCK) == 0 else {
      throw POSIXError(.EIO)
    }
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = arguments
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    try process.run()

    let deadline = ContinuousClock.now + .seconds(self == .quality ? 35 : 4)
    return try await withTaskCancellationHandler {
      defer { if !Task.isCancelled && process.isRunning { process.terminate() } }
      var data = Data()
      var bytes = [UInt8](repeating: 0, count: 16_384)
      while true {
        try Task.checkCancellation()
        guard ContinuousClock.now < deadline else { throw POSIXError(.ETIMEDOUT) }
        let count = Darwin.read(reader.fileDescriptor, &bytes, bytes.count)
        if count > 0 {
          guard data.count + count <= 4_194_304 else { throw POSIXError(.EFBIG) }
          data.append(contentsOf: bytes.prefix(count))
          continue
        }
        if count == 0, !process.isRunning {
          guard process.terminationStatus == 0 else { throw POSIXError(.EIO) }
          return data
        }
        if count < 0 && errno != EAGAIN && errno != EINTR { throw POSIXError(.EIO) }
        try await Task.sleep(for: .milliseconds(self == .quality ? 100 : 30))
      }
    } onCancel: {
      if process.isRunning { process.terminate() }
    }
  }
}

struct PulseSpeedResult: Sendable, Equatable {
  let download: Double
  let upload: Double
  let idle: Double
  let loaded: Double

  init(_ data: Data) throws {
    struct Report: Decodable {
      let dlThroughput: Double
      let ulThroughput: Double
      let baseRtt: Double
      let responsiveness: Double
      let errorCode: Int?
    }
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    let report = try decoder.decode(Report.self, from: data)
    guard (report.errorCode ?? 0) == 0,
      report.dlThroughput > 0, report.ulThroughput > 0, report.baseRtt >= 0,
      report.responsiveness > 0
    else { throw POSIXError(.ENODATA) }
    download = report.dlThroughput / 1_000_000
    upload = report.ulThroughput / 1_000_000
    idle = report.baseRtt
    // vx-bot/NOTE: Apple reports loaded responsiveness in round trips per minute.
    loaded = 60_000 / report.responsiveness
    guard loaded.isFinite else { throw POSIXError(.ERANGE) }
  }
}
