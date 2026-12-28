import Foundation

public struct DDCControlSettings: Codable, Equatable, Sendable {
  public var enabled = true
  public var codes: [UInt8] = []
  public var minimum = 0
  public var maximum = 0
  public var curve = 1.0
  public var inverted = false
  public var writeOnly = false
  public var initialValue = 0

  public init() {}

  func commands(for control: Control) -> [UInt8] {
    codes.isEmpty ? [control.rawValue] : codes
  }
}

public struct DDCSettings: Codable, Equatable, Sendable {
  // vx-bot/NOTE: Limit remapping to MCCS backlight, contrast, speaker volume and mute.
  public static let allowedCodes: [UInt8] = [0x10, 0x12, 0x13, 0x62, 0x6B, 0x6D, 0x6F, 0x71, 0x8D]

  public var attempts = 2
  public var delayMilliseconds = 50
  private var controls: [Control: DDCControlSettings] = [:]

  public init() {}

  public subscript(_ control: Control) -> DDCControlSettings {
    get { controls[control] ?? DDCControlSettings() }
    set { controls[control] = newValue == DDCControlSettings() ? nil : newValue }
  }

  public func validationError(for control: Control) -> String? {
    let profile = self[control]
    guard profile.enabled else { return nil }
    guard (1...5).contains(attempts), (10...200).contains(delayMilliseconds) else {
      return "Use 1–5 read attempts and a delay of 10–200 ms."
    }
    let codes = profile.commands(for: control)
    guard codes.count <= 4, Set(codes).count == codes.count,
      codes.allSatisfy(Self.allowedCodes.contains)
    else { return "Choose up to four distinct supported control codes." }
    for key in Control.allCases where key != control && self[key].enabled {
      if !Set(codes).isDisjoint(with: self[key].commands(for: key)) {
        return "Each code can belong to only one enabled control."
      }
    }
    if control == .mute {
      return profile.writeOnly && !(1...2).contains(profile.initialValue)
        ? "Use 1 for muted or 2 for unmuted." : nil
    }
    guard (0..<Int(UInt16.max)).contains(profile.minimum),
      (0...Int(UInt16.max)).contains(profile.maximum),
      profile.maximum == 0 || profile.maximum > profile.minimum
    else { return "Use a maximum above the minimum, or 0 for automatic detection." }
    guard (0.25...4.0).contains(profile.curve) else { return "Use a curve from 0.25 to 4." }
    if profile.writeOnly {
      guard profile.maximum > 0, (profile.minimum...profile.maximum).contains(profile.initialValue)
      else { return "Set an explicit maximum and an initial value within range." }
    }
    return nil
  }
}

public struct Level: Sendable, Equatable {
  public let current: UInt16
  public let minimum: UInt16
  public let maximum: UInt16
  public let deviceMaximum: UInt16
  public let isAssumed: Bool
  private let curve: Double
  private let inverted: Bool

  public init(current: UInt16, maximum: UInt16) {
    self.init(
      current: current, deviceMaximum: maximum, minimum: 0, maximum: max(1, maximum),
      curve: 1, inverted: false, isAssumed: false)
  }

  private init(
    current: UInt16, deviceMaximum: UInt16, minimum: UInt16, maximum: UInt16,
    curve: Double, inverted: Bool, isAssumed: Bool
  ) {
    self.current = current
    self.deviceMaximum = deviceMaximum
    self.minimum = minimum
    self.maximum = maximum
    self.curve = curve
    self.inverted = inverted
    self.isAssumed = isAssumed
  }

  init?(current: UInt16, reportedMaximum: UInt16, control: Control, profile: DDCControlSettings) {
    if control == .mute {
      guard current == 1 || current == 2 else { return nil }
      self.init(
        current: current, deviceMaximum: reportedMaximum, minimum: 1, maximum: 2,
        curve: 1, inverted: false, isAssumed: profile.writeOnly)
      return
    }
    guard let minimum = UInt16(exactly: profile.minimum),
      let maximum = UInt16(exactly: profile.maximum == 0 ? Int(reportedMaximum) : profile.maximum),
      maximum > minimum, current <= max(maximum, reportedMaximum),
      (0.25...4).contains(profile.curve)
    else { return nil }
    self.init(
      current: current, deviceMaximum: reportedMaximum, minimum: minimum, maximum: maximum,
      curve: profile.curve, inverted: profile.inverted, isAssumed: profile.writeOnly)
  }

  public func replacing(current: UInt16) -> Level {
    Level(
      current: current, deviceMaximum: deviceMaximum, minimum: minimum, maximum: maximum,
      curve: curve, inverted: inverted, isAssumed: isAssumed)
  }

  public var fraction: Double {
    let clamped = min(max(current, minimum), maximum)
    let linear = Double(clamped - minimum) / Double(maximum - minimum)
    let value = pow(linear, 1 / curve)
    return inverted ? 1 - value : value
  }

  public func scaled(_ value: Double) -> UInt16 {
    guard value.isFinite else { return current }
    let clamped = max(0, min(1, value))
    if curve == 1 { return linearCommand(Float(clamped)) }
    let curved = pow(inverted ? 1 - clamped : clamped, curve)
    return minimum + UInt16((curved * Double(maximum - minimum)).rounded())
  }

  public func brightness(at position: Double, scale: BrightnessScale) -> (
    hardware: UInt16, software: Double
  ) {
    let output = scale.levels(at: position)
    // vx-bot/REF: MonitorControl OtherDisplay.setDirectBrightness and convValueToDDC.
    // Linear half steps depend on rounding the slider before subtracting the
    // handoff. Power curves need Double to keep low raw steps reversible.
    guard curve == 1, output.hardware > 0, output.hardware < 1 else {
      return (scaled(output.hardware), output.software)
    }
    let boundary = Float(scale.threshold)
    let fraction = min(1, (Float(position) - boundary) * (1 / (1 - boundary)))
    return (linearCommand(fraction), output.software)
  }

  // vx-bot/REF: MonitorControl rounds linear DDC commands after applying the range in Float.
  private func linearCommand(_ fraction: Float) -> UInt16 {
    let value = inverted ? 1 - fraction : fraction
    let raw = Float(minimum) + value * Float(maximum - minimum)
    return UInt16(raw.rounded())
  }
}
