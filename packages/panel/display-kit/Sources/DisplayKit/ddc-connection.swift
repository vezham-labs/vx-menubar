import Foundation

protocol DDCTransport: AnyObject {
  func read(code: UInt8, delayMilliseconds: Int) -> [UInt8]?
  func write(code: UInt8, value: UInt16) -> Bool
}

final class DDCConnection {
  private let transport: any DDCTransport
  private let settings: DDCSettings
  private(set) var levels: [Control: Level] = [:]

  init(transport: any DDCTransport, settings: DDCSettings) {
    self.transport = transport
    self.settings = settings
  }

  func probe(previous: DDCConnection? = nil) {
    for control in Control.allCases {
      guard !Task.isCancelled else { return }
      let profile = settings[control]
      guard profile.enabled, settings.validationError(for: control) == nil else { continue }
      if profile.writeOnly {
        // vx-bot/NOTE: Read failures never opt a control into writes. Preserve the last
        // acknowledged setting across refreshes instead of jumping back to the seed.
        if let previous, previous.settings[control] == profile, let last = previous.levels[control]
        {
          levels[control] = last
        } else if let initial = UInt16(exactly: profile.initialValue) {
          levels[control] = Level(
            current: initial, reportedMaximum: 0, control: control, profile: profile)
        }
        continue
      }

      if let level = read(control) { levels[control] = level }
    }
  }

  private func read(_ control: Control, expecting value: UInt16? = nil) -> Level? {
    let profile = settings[control]
    guard let code = profile.commands(for: control).first else { return nil }
    for _ in 0..<settings.attempts {
      guard !Task.isCancelled else { return nil }
      if let bytes = transport.read(code: code, delayMilliseconds: settings.delayMilliseconds),
        let level = DDC.parse(bytes, for: control, profile: profile),
        value == nil || level.current == value
      {
        return level
      }
    }
    return nil
  }

  func write(_ control: Control, value: UInt16) -> Bool {
    guard let level = levels[control], (level.minimum...level.maximum).contains(value)
    else { return false }
    for code in settings[control].commands(for: control) {
      let first = transport.write(code: code, value: value)
      usleep(10_000)
      guard transport.write(code: code, value: value) || first else { return false }
    }
    // vx-bot/NOTE: A bridge can accept a volume write while the monitor stays at full
    // volume. The next command may unmute it, so confirm readable audio controls first.
    if !level.isAssumed, control == .volume || control == .mute {
      usleep(10_000)
      guard let confirmed = read(control, expecting: value) else { return false }
      levels[control] = confirmed
    } else {
      levels[control] = level.replacing(current: value)
    }
    return true
  }
}
