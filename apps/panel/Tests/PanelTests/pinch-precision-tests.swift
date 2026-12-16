import AppKit
import Testing

@testable import Panel

@Suite @MainActor struct PinchPrecisionTests {
  @Test func reciprocalPinchesStayOnStartingSideOfUnity() throws {
    let field = CGEventField(rawValue: 113)!
    for delta in [0.04, -0.04, 0.02, -0.02] {
      let source = NativeGestureSource()
      var scale = 1.0
      var count = 0
      let receiver = NativeGestureReceiver { event in
        guard let native = NSEvent(cgEvent: event) else {
          Issue.record("Decode failed")
          return
        }
        scale *= 1 + native.magnification
        count += 1
      }
      for value in [delta, 1 / (1 + delta) - 1] {
        for i in 0..<20 {
          let event = makeTestGesture(kind: 8, phase: i == 0 ? 1 : i == 19 ? 4 : 2)
          if i > 0 && i < 19 { event.setDoubleValueField(field, value: value) }
          let packet = try #require(source.capture(event))
          #expect(receiver.receive(packet, at: CGPoint(x: 200, y: 200)))
        }
      }
      #expect(count == 40)
      #expect(abs(scale - 1) < 0.000001)
      // AppKit applies resistance if Float roundoff takes the view past unity.
      #expect(delta > 0 ? scale >= 1 : scale <= 1)
    }
  }

  @Test func realCrossingsAndUnrelatedPinchesKeepTheirDeltas() {
    let now = ContinuousClock.now
    let positive = Double(Float(0.04))
    let inverse = Double(Float(1 / 1.04 - 1))
    for reset in ["cancel", "different position", "timeout", "release", "larger crossing"] {
      var state = PinchPrecision()
      _ = state.delta(0, phase: 1, at: .zero, now: now)
      for _ in 0..<18 { _ = state.delta(positive, phase: 2, at: .zero, now: now) }
      _ = state.delta(0, phase: reset == "cancel" ? 8 : 4, at: .zero, now: now)
      if reset == "release" { state = PinchPrecision() }
      let point: CGPoint = reset == "different position" ? CGPoint(x: 45, y: 20) : .zero
      let t = reset == "timeout" ? now.advanced(by: .seconds(3)) : now
      _ = state.delta(0, phase: 1, at: point, now: t)
      for i in 0..<18 {
        let value = reset == "larger crossing" && i == 17 ? inverse - 0.0001 : inverse
        let sent = state.delta(value, phase: 2, at: point, now: t)
        #expect(sent == value)
      }
    }
  }
}
