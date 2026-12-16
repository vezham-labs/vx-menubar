import DisplayKit
import Foundation

struct BrightnessRamp {
  // vx-bot/NOTE: Resolve against the most recent request after every display write.
  static func next(from current: Double, to target: Double, boundary: Double?, smooth: Bool)
    -> Double
  {
    let distance = abs(target - current)
    guard smooth, distance > 0.022 else { return target }
    let step = max(0.022, distance * 0.45)
    let value = current < target ? current + step : current - step
    if let boundary, (current - boundary) * (value - boundary) < 0 { return boundary }
    return value
  }
}

struct MonitorSound: Equatable {
  var volume: Double
  var muted: Bool
  var lastAudible: Double

  init(volume: Double, muted: Bool?, lastAudible: Double = 0.0625) {
    self.volume = volume
    self.muted = muted ?? (volume == 0)
    self.lastAudible = volume > 0 ? volume : lastAudible
  }

  mutating func adjust(_ control: Control, to value: Double, nativeMute: Bool) {
    if control == .volume {
      muted = value == 0
      if value > 0 { lastAudible = value }
    } else {
      muted = value > 0
    }
    volume = muted && !nativeMute ? 0 : lastAudible
  }

  // vx-bot/NOTE: Set the target level before unmuting to avoid a burst at the old volume.
  func writes(from current: MonitorSound, nativeMute: Bool) -> [(Control, Double)] {
    var writes: [(Control, Double)] = []
    if nativeMute && muted && !current.muted { writes.append((.mute, 1)) }
    if volume != current.volume { writes.append((.volume, volume)) }
    if nativeMute && !muted && current.muted { writes.append((.mute, 0)) }
    return writes
  }
}

enum AudioRouting {
  enum Destination: Equatable {
    case system
    case monitor(Int)
  }

  static func destination(
    for control: Control, output: String, volume: Double?, muted: Bool?, monitors: [String]
  ) -> Destination? {
    guard control == .volume || control == .mute else { return nil }
    if control == .volume ? volume != nil : muted != nil { return .system }
    return match(output: output, monitors: monitors).map(Destination.monitor)
  }

  static func match(output: String, monitors: [String]) -> Int? {
    func normalized(_ value: String) -> String {
      value.lowercased().filter { $0.isLetter || $0.isNumber }
    }
    let key = normalized(output)
    guard !key.isEmpty else { return nil }
    let matches = monitors.indices.filter { normalized(monitors[$0]) == key }
    return matches.count == 1 ? matches.first : nil
  }
}
