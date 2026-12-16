import CoreGraphics

// vx-bot/NOTE: Quartz stores each relative zoom as a Float. A reciprocal pinch
// can cross its starting scale by a few rounding bits and trigger AppKit's
// resistance near 100%. Keep intentional crossings and all intermediate deltas.
struct PinchPrecision {
  private var scale = 1.0
  private var errorBound = 0.0
  private var lastEnd: ContinuousClock.Instant?
  private var anchor = CGPoint.zero
  private var secondLeg = false

  static func roundingError(for value: Double) -> Double {
    0.5 * Double(Float(value).ulp) / (1 + value) + 2 * Double.ulpOfOne
  }

  mutating func delta(
    _ value: Double, phase: Int64, at point: CGPoint, now: ContinuousClock.Instant = .now,
    batchError: Double? = nil
  ) -> Double {
    if phase == 1 {
      if let lastEnd, now - lastEnd < .seconds(2), anchor == point {
        secondLeg = true
      } else {
        self = Self()
      }
      lastEnd = nil
      anchor = point
    }
    guard phase != 8, 1 + value > 0, value.isFinite else {
      self = Self()
      return value
    }
    let next = scale * (1 + value)
    errorBound += batchError ?? Self.roundingError(for: value)
    var result = value
    if phase == 2, abs(next - 1) <= min(errorBound, 1e-6),
      (scale > 1 && next < 1) || (scale < 1 && next > 1)
    {
      let inverse = Float(1 / scale - 1)
      result = Double(scale > 1 ? inverse.nextUp : inverse.nextDown)
    }
    scale *= 1 + result
    if phase == 4 {
      if secondLeg { self = Self() } else { lastEnd = now }
    }
    return result
  }
}
