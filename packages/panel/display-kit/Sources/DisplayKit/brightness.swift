import Foundation

/// A single slider spanning dimming at minimum backlight and the hardware range above it.
public struct BrightnessScale: Equatable, Sendable {
  public static let defaultPercent = 50
  public static let percentages = Array(stride(from: 10, through: 90, by: 5))
  public let percent: Int
  public var threshold: Double { Double(percent) / 100 }

  public init(percent: Int = Self.defaultPercent) {
    self.percent =
      percent == 0 || Self.percentages.contains(percent) ? percent : Self.defaultPercent
  }

  public func levels(at position: Double) -> (hardware: Double, software: Double) {
    let value = min(1, max(0, position))
    if value < threshold { return (0, value / threshold) }
    return ((value - threshold) / (1 - threshold), 1)
  }

  public func position(hardware: Double, software: Double) -> Double {
    if hardware <= 0 { return threshold * min(1, max(0, software)) }
    return threshold + (1 - threshold) * min(1, hardware)
  }
}
