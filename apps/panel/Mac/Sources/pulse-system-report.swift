import Darwin
import Foundation
import Synchronization

// vx-bot/NOTE: System reports can take longer than a sample. Publish the last reading
// while one bounded, read-only request runs off the sampling path.
final class PulseSystemReport<Value: Sendable>: Sendable {
  enum Source: Sendable {
    case power, startupDisk, topSystem
    case systemCPU([PulseProcessSystem.Entry])

    var retryAfter: Duration {
      switch self {
      case .power, .startupDisk: .seconds(300)
      case .topSystem: .seconds(30)
      case .systemCPU: .seconds(2)
      }
    }
  }
  private let source: Source
  private let cache: Mutex<Cache>
  private let parse: @Sendable (Data, Date) -> Value?

  convenience init(
    _ source: Source, interval: Duration, parse: @escaping @Sendable (Data) -> Value?
  ) {
    self.init(source, interval: interval) { data, _ in parse(data) }
  }

  init(
    _ source: Source, interval: Duration, parseSample: @escaping @Sendable (Data, Date) -> Value?
  ) {
    self.source = source
    self.parse = parseSample
    cache = Mutex(Cache(interval: interval))
  }

  struct Cache {
    let interval: Duration
    private(set) var value: Value?
    private var nextRefresh: ContinuousClock.Instant?
    private var refreshing = false

    mutating func begin(at now: ContinuousClock.Instant) -> Bool {
      guard !refreshing, nextRefresh.map({ now >= $0 }) ?? true else { return false }
      refreshing = true
      return true
    }

    mutating func finish(
      _ result: Value?, at now: ContinuousClock.Instant, retryAfter: Duration = .seconds(300)
    ) {
      value = result
      nextRefresh = now + (result == nil ? retryAfter : interval)
      refreshing = false
    }
  }

  func current() -> Value? {
    cache.withLock { state in
      if state.begin(at: .now) {
        Task.detached(priority: .utility) { [self] in
          let result = try? await read()
          cache.withLock {
            $0.finish(
              result, at: .now, retryAfter: source.retryAfter)
          }
        }
      }
      return state.value
    }
  }

  private func read() async throws -> Value? {
    let process = Process()
    switch source {
    case .power:
      process.executableURL = URL(filePath: "/usr/sbin/system_profiler")
      process.arguments = ["SPPowerDataType", "-json", "-timeout", "3"]
    case .topSystem:
      process.executableURL = URL(filePath: "/usr/bin/top")
      // vx-bot/NOTE: The same report covers small protected login processes.
      // Ordinary system rows are still limited to the first 32 by the decoder.
      process.arguments = [
        "-F", "-R", "-l", "1", "-n", "4096", "-o", "mem", "-stats", "pid,uid,mem",
      ]
      process.environment = ["LC_ALL": "C"]
      process.qualityOfService = .background
    case .systemCPU(let entries):
      let targets = entries.compactMap { entry -> String? in
        guard entry.pid > 1, entry.identity.uid < 500,
          PulseProcessSystem.Identity.read(entry.pid) == entry.identity
        else { return nil }
        return String(entry.pid)
      }
      guard !targets.isEmpty else { return nil }
      process.executableURL = URL(filePath: "/bin/ps")
      process.arguments = ["-p", targets.joined(separator: ","), "-o", "pid=,uid=,pcpu="]
      process.environment = ["LC_ALL": "C"]
      process.qualityOfService = .background
    case .startupDisk:
      process.executableURL = URL(filePath: "/usr/sbin/diskutil")
      process.arguments = ["info", "-plist", "/"]
    }
    process.standardInput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    let pipe = Pipe()
    process.standardOutput = pipe
    let reader = pipe.fileHandleForReading
    defer { try? reader.close() }
    guard fcntl(reader.fileDescriptor, F_SETFL, O_NONBLOCK) == 0 else { return nil }
    let started = Date.now
    try process.run()
    defer { if process.isRunning { process.terminate() } }

    let deadline = ContinuousClock.now + .seconds(5)
    var data = Data()
    var bytes = [UInt8](repeating: 0, count: 8192)
    while .now < deadline {
      try Task.checkCancellation()
      let count = Darwin.read(reader.fileDescriptor, &bytes, bytes.count)
      if count > 0 {
        guard data.count + count <= 262_144 else { return nil }
        data.append(contentsOf: bytes.prefix(count))
      } else {
        if count == 0, !process.isRunning {
          return process.terminationStatus == 0 ? parse(data, started) : nil
        }
        if count < 0, errno != EAGAIN, errno != EINTR { return nil }
        try await Task.sleep(for: .milliseconds(40))
      }
    }
    return nil
  }
}
