import CoreGraphics
import Testing

@testable import Panel

@Suite struct PreviewZoomTests {
  private func matches(delta: Double, point: CGPoint = .zero, pause: Duration = .milliseconds(500))
    -> Bool
  {
    var trip = PreviewRoundTrip()
    let start = ContinuousClock.now
    _ = trip.begin(at: .zero, now: start)
    for _ in 0..<18 { trip.change(Double(Float(0.04))) }
    _ = trip.end(now: start)
    _ = trip.begin(at: point, now: start + pause)
    for _ in 0..<18 { trip.change(Double(Float(delta))) }
    return trip.end(now: start + pause)
  }

  @Test func onlyAnImmediateReciprocalPairQualifies() {
    let inverse = 1.0 / 1.04 - 1
    #expect(matches(delta: inverse))
    #expect(!matches(delta: -0.04))
    #expect(!matches(delta: inverse, point: CGPoint(x: 1, y: 0)))
    #expect(!matches(delta: inverse, pause: .seconds(2)))
  }

  @Test func correctionRecoversOriginalWidthInEitherDirection() throws {
    let start = CGSize(width: 1200, height: 1800)
    for width in [1100.0, 1300.0] {
      let size = CGSize(width: width, height: width * 1.5)
      let delta = try #require(PreviewRoundTrip.adjustment(from: start, to: size))
      #expect(abs(width * (1 + delta) - start.width) < 1e-8)
    }
  }

  @Test func ignoreRelayoutsOutliersAndSubpixelJitter() {
    let start = CGSize(width: 1200, height: 1800)
    for size in [
      CGSize.zero, CGSize(width: 1100, height: 1800), CGSize(width: 800, height: 1200),
      CGSize(width: 1200.4, height: 1800.6),
    ] {
      #expect(PreviewRoundTrip.adjustment(from: start, to: size) == nil)
    }
  }
}
