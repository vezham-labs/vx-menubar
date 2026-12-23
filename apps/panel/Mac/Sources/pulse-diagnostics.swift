import Foundation

enum PulseDriveHealth: String, Sendable {
  case verified, failing

  static let report = PulseSystemReport<Self>(.startupDisk, interval: .seconds(900), parse: parse)

  static func parse(_ data: Data) -> Self? {
    struct Info: Decodable {
      let status: String
      enum CodingKeys: String, CodingKey { case status = "SMARTStatus" }
    }
    guard let info = try? PropertyListDecoder().decode(Info.self, from: data) else { return nil }
    return Self(rawValue: info.status.lowercased())
  }
}

// vx-bot/NOTE: A short burst can affect the score. Only sustained load should
// produce a warning, and neither time asleep nor missing samples count.
struct PulseCPUAdvisory {
  private var began: ContinuousClock.Instant?
  private var last: ContinuousClock.Instant?
  private(set) var active = false

  mutating func append(_ percent: Double?, at time: ContinuousClock.Instant) {
    guard let percent, (85...100).contains(percent) else {
      self = Self()
      return
    }
    if let last, time <= last || time - last > .seconds(4) { began = nil }
    let start = began ?? time
    began = start
    last = time
    active = time - start >= .seconds(30)
  }

  static let message = "CPU use stayed at or above 85% for 30 seconds. Check Top Processes."
}

struct PulseDiskLoad {
  private var started: ContinuousClock.Instant?
  private var previous: ContinuousClock.Instant?
  private(set) var heavy = false

  mutating func append(_ io: PulseSnapshot.IO?, at time: ContinuousClock.Instant) {
    defer { previous = time }
    guard let read = io?.readRate, let write = io?.writeRate, read.isFinite, write.isFinite,
      read >= 0, write >= 0, read + write >= 100
    else {
      started = nil
      heavy = false
      return
    }
    if let previous, time <= previous || time - previous > .seconds(3) { started = nil }
    let start = started ?? time
    started = start
    heavy = time - start >= .seconds(5)
  }
}

extension PulseSnapshot {
  static func advisories(drive: PulseDriveHealth?, heavy: Bool, uptimeMinutes: Int?) -> [String] {
    var notes = [String]()
    if drive == .failing { notes.append("Drive failure risk. Back up this Mac promptly.") }
    if heavy { notes.append("Heavy disk activity for at least five seconds.") }
    if let uptimeMinutes, uptimeMinutes >= 14 * 24 * 60 {
      notes.append("At least two weeks since restart. Consider restarting if apps feel slow.")
    }
    return notes
  }
}
