import AppKit
import Testing

@testable import Panel

@Suite @MainActor struct PinchDeliveryTests {
  private let field = CGEventField(rawValue: 113)!

  private func event(_ phase: Int64, _ value: Double = 0) -> CGEvent {
    let e = makeTestGesture(kind: 8, phase: phase)
    e.setDoubleValueField(field, value: value)
    return e
  }

  @Test func burstCombinesRelativeZoomAndEndsOnce() {
    var sent = [CGEvent]()
    let delivery = PinchDelivery(interval: .seconds(10)) { sent.append($0) }
    delivery.receive(event(1))
    for _ in 0..<18 { delivery.receive(event(2, 0.04)) }
    delivery.receive(event(4))
    #expect(sent.count == 1)
    delivery.finish()
    delivery.finish()
    #expect(sent.compactMap { NSEvent(cgEvent: $0)?.phase } == [.began, .changed, .ended])
    let scale = sent.reduce(1.0) { $0 * (1 + $1.getDoubleValueField(field)) }
    #expect(abs(scale - pow(1.04, 18)) < 0.000001)
  }

  @Test func reciprocalBurstsPreserveTheStartingSideOfUnity() {
    for (delta, count) in [(0.02, 6), (0.04, 14), (-0.04, 10)] {
      var sent = [CGEvent]()
      let delivery = PinchDelivery(interval: .seconds(10)) { sent.append($0) }
      for step in [delta, 1 / (1 + delta) - 1] {
        delivery.receive(event(1))
        for _ in 0..<count { delivery.receive(event(2, step)) }
        delivery.receive(event(4))
      }
      delivery.finish()
      #expect(sent.count == 6)
      let scale = sent.reduce(1.0) { $0 * (1 + $1.getDoubleValueField(field)) }
      #expect(abs(scale - 1) < 0.000001)
      #expect(delta > 0 ? scale >= 1 : scale <= 1)
    }
  }

  @Test func cancellingAnActivePinchDropsOnlyUndeliveredMotion() throws {
    var sent = [CGEvent]()
    let receiver = NativeGestureReceiver(pinchInterval: .seconds(10)) { sent.append($0) }
    for e in [event(1), event(2, 0.1), event(2, 0.1)] {
      let packet = try #require(NativeGestureSource().capture(e))
      #expect(receiver.receive(packet, at: .zero))
    }
    receiver.cancel(at: .zero)
    receiver.cancel(at: .zero)
    #expect(sent.compactMap { NSEvent(cgEvent: $0)?.phase } == [.began, .cancelled])
  }

  @Test func previewSpacingIsChosenOnceForTheEntireGesture() async throws {
    var checks = 0
    var sent = [CGEvent]()
    let delivery = PinchDelivery(
      interval: .milliseconds(1),
      isPreview: {
        checks += 1
        return true
      },
      deliver: { sent.append($0) })
    delivery.receive(event(1))
    for _ in 0..<8 { delivery.receive(event(2, 0.01)) }
    delivery.receive(event(4))
    let deadline = ContinuousClock.now.advanced(by: .seconds(2))
    while sent.last.map({ NSEvent(cgEvent: $0)?.phase != .ended }) == true
      && ContinuousClock.now < deadline
    {
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(checks == 1)
    let start = try #require(sent.first?.timestamp)
    let end = try #require(sent.last?.timestamp)
    #expect(end >= start + 60_000_000)
    #expect(sent.last.flatMap { NSEvent(cgEvent: $0)?.phase } == .ended)
  }

  @Test func deferredChangePrecedesEndWithoutMoreInput() async throws {
    var sent = [CGEvent]()
    let delivery = PinchDelivery(interval: .milliseconds(5)) { sent.append($0) }
    delivery.receive(event(1))
    delivery.receive(event(2, 0.05))
    delivery.receive(event(4))
    let deadline = ContinuousClock.now.advanced(by: .seconds(2))
    while sent.count < 3 && ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(sent.compactMap { NSEvent(cgEvent: $0)?.phase } == [.began, .changed, .ended])
  }
}
