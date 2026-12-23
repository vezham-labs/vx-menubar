import Darwin
import Foundation
import Synchronization

// vx-bot/NOTE: IOPS reports charge and its scale. Only the power report gives
// the calibrated maximum capacity shown in Battery Health on this Mac.
enum PulseBatteryCapacity {
  struct Cache {
    private(set) var value: Int?
    private var nextRefresh: ContinuousClock.Instant?
    private var refreshing = false

    mutating func begin(at now: ContinuousClock.Instant) -> Bool {
      guard !refreshing, nextRefresh.map({ now >= $0 }) ?? true else { return false }
      refreshing = true
      return true
    }

    mutating func finish(_ capacity: Int?, at now: ContinuousClock.Instant) {
      value = capacity
      nextRefresh = now + .seconds(capacity == nil ? 300 : 3600)
      refreshing = false
    }
  }

  private static let cache = Mutex(Cache())

  static func current() -> Int? {
    cache.withLock { state in
      if state.begin(at: .now) {
        Task.detached(priority: .utility) {
          let result = try? await read()
          cache.withLock { $0.finish(result, at: .now) }
        }
      }
      return state.value
    }
  }

  static func parse(_ data: Data) -> Int? {
    struct Entry: Decodable {
      struct Health: Decodable {
        let capacity: String?
        enum CodingKeys: String, CodingKey {
          case capacity = "sppower_battery_health_maximum_capacity"
        }
      }
      let health: Health?
      enum CodingKeys: String, CodingKey {
        case health = "sppower_battery_health_info"
      }
    }
    guard let report = try? JSONDecoder().decode([String: [Entry]].self, from: data),
      let percent = report["SPPowerDataType"]?.compactMap({ $0.health?.capacity }).first,
      percent.wholeMatch(of: /[0-9]{1,3}%/) != nil,
      let value = Int(percent.dropLast()), (1...100).contains(value)
    else { return nil }
    return value
  }

  static func read() async throws -> Int? {
    let process = Process()
    process.executableURL = URL(filePath: "/usr/sbin/system_profiler")
    process.arguments = ["SPPowerDataType", "-json", "-timeout", "3"]
    process.standardInput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    let pipe = Pipe()
    process.standardOutput = pipe
    let reader = pipe.fileHandleForReading
    defer { try? reader.close() }
    guard fcntl(reader.fileDescriptor, F_SETFL, O_NONBLOCK) == 0 else { return nil }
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
          return process.terminationStatus == 0 ? parse(data) : nil
        }
        if count < 0, errno != EAGAIN, errno != EINTR { return nil }
        try await Task.sleep(for: .milliseconds(40))
      }
    }
    return nil
  }
}
