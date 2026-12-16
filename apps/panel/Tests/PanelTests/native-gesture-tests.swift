import AppKit
import LinkKit
import Testing

@testable import Panel

func makeTestGesture(kind: Int64, phase: Int64) -> CGEvent {
  let event = CGEvent(source: nil)!
  event.type = CGEventType(rawValue: 29)!
  event.setIntegerValueField(CGEventField(rawValue: 110)!, value: kind)
  event.setIntegerValueField(CGEventField(rawValue: 132)!, value: phase)
  return event
}

@Suite @MainActor struct NativeGestureTests {
  private let source = NativeGestureSource()
  private let point = CGPoint(x: 150, y: 67)

  @Test func interactivePinchAndRotationPreserveReversalAndCancellation() throws {
    for kind: Int64 in [5, 8] {
      var output: [CGEvent] = []
      let receiver = NativeGestureReceiver { output.append($0) }
      let phases: [NSEvent.Phase] = [
        .began, .changed, .changed, .cancelled, .began, .changed, .ended,
      ]
      let values = [0.0, 0.125, -0.125, 0, 0, 0.25, 0]
      for (i, phase) in [1, 2, 2, 8, 1, 2, 4].enumerated() {
        let e = makeTestGesture(kind: kind, phase: Int64(phase))
        e.location = CGPoint(x: 1800, y: 900)
        e.flags = .maskCommand
        e.setIntegerValueField(.eventTargetUnixProcessID, value: 1776)
        e.setDoubleValueField(CGEventField(rawValue: kind == 5 ? 114 : 113)!, value: values[i])
        let packet = try #require(source.capture(e))
        let encoded = try JSONEncoder().encode(Message.gesture(packet))
        guard case .gesture(let decoded) = try JSONDecoder().decode(Message.self, from: encoded)
        else {
          Issue.record("Wrong Link message")
          return
        }
        #expect(receiver.receive(decoded, at: point))
        let delivered = try #require(output.last)
        #expect(delivered.location == point && delivered.flags.isEmpty)
        #expect(delivered.getIntegerValueField(.eventTargetUnixProcessID) == 0)
        let n = try #require(NSEvent(cgEvent: delivered))
        #expect(n.phase == phases[i])
        if kind == 5 {
          #expect(n.type == .rotate)
          #expect(Double(n.rotation) == values[i])
        } else {
          #expect(n.type == .magnify)
          #expect(Double(n.magnification) == values[i])
        }
      }
      receiver.cancel(at: point)
      #expect(output.count == phases.count)
    }
  }

  @Test func fourDirectionalSwipesPreserveAxes() throws {
    var output: [CGEvent] = []
    let receiver = NativeGestureReceiver(isPreview: { false }, deliver: { output.append($0) })
    for (axis, x, y) in [(1, 0, 1), (2, 0, -1), (4, 1, 0), (8, -1, 0)] {
      let event = makeTestGesture(kind: 16, phase: 1)
      event.setIntegerValueField(CGEventField(rawValue: 115)!, value: Int64(axis))
      let packet = try #require(source.capture(event))
      #expect(receiver.receive(packet, at: point))
      let raw = try #require(output.last)
      let n = try #require(NSEvent(cgEvent: raw))
      #expect(n.type == .swipe)
      #expect(n.deltaX == CGFloat(x) && n.deltaY == CGFloat(y))
      receiver.cancel(at: point)
    }
  }

  @Test func previewSwipesTurnExactlyOnePagePerDirection() throws {
    var output = [CGEvent]()
    let receiver = NativeGestureReceiver(isPreview: { true }, deliver: { output.append($0) })
    for (phase, direction): (Int64, Int64) in [
      (0, 4), (1, 8), (2, 0), (4, 0), (8, 4), (0, 1), (0, 2),
    ] {
      let event = makeTestGesture(kind: 16, phase: phase)
      let field = CGEventField(rawValue: 115)!
      event.setIntegerValueField(field, value: direction)
      let packet = try #require(source.capture(event))
      #expect(receiver.receive(packet, at: point))
      #expect(event.getIntegerValueField(field) == direction)
    }
    receiver.cancel(at: point)
    #expect(output.compactMap { NSEvent(cgEvent: $0)?.deltaY } == [-1, 1, 1, -1])
    #expect(output.allSatisfy { NSEvent(cgEvent: $0)?.deltaX == 0 })
  }

  @Test func interruptionTerminatesOnlyActiveGesturesOnce() throws {
    var output = [CGEvent]()
    let receiver = NativeGestureReceiver { output.append($0) }
    for kind: Int64 in [5, 8] {
      let packet = try #require(source.capture(makeTestGesture(kind: kind, phase: 1)))
      #expect(receiver.receive(packet, at: point))
    }
    receiver.cancel(at: point)
    receiver.cancel(at: point)
    #expect(output.count == 4)
    #expect(output.suffix(2).allSatisfy { NSEvent(cgEvent: $0)?.phase == .cancelled })
  }

  @Test func dockAndFluidStreamPreserveSignedProgress() throws {
    for (raw, subtype) in [(30, 23), (31, 27)] {
      var output = [CGEvent]()
      let receiver = NativeGestureReceiver { output.append($0) }
      let field = CGEventField(rawValue: 124)!
      for delta in [0.0, -0.25, -0.125, 0] {
        let e = makeTestGesture(kind: Int64(subtype), phase: output.isEmpty ? 1 : 2)
        e.type = CGEventType(rawValue: UInt32(raw))!
        e.setIntegerValueField(CGEventField(rawValue: 110)!, value: Int64(subtype))
        e.setIntegerValueField(CGEventField(rawValue: 123)!, value: 1)
        e.setDoubleValueField(field, value: delta)
        let packet = try #require(source.capture(e))
        #expect(receiver.receive(packet, at: point))
        #expect(output.last?.getDoubleValueField(field) == delta)
      }
      receiver.cancel(at: point)
      #expect(output.count == 5)
      #expect(output.last?.getIntegerValueField(CGEventField(rawValue: 132)!) == 8)
    }
  }

  @Test func filtersUnrelatedEventsAtBothEnds() throws {
    let sink = NativeGestureReceiver { _ in Issue.record("Unexpected input") }
    for type: CGEventType in [
      .keyDown, .keyUp, .flagsChanged, .mouseMoved, .leftMouseDown, .scrollWheel,
    ] {
      let e = CGEvent(source: nil)!
      e.type = type
      #expect(!NativeGestureSource.handles(type))
      #expect(source.capture(e) == nil)
      let bytes = try #require(e.data)
      let forged = try #require(NativeGesture(bytes as Data))
      #expect(!sink.receive(forged, at: point))
    }
    #expect(source.capture(makeTestGesture(kind: 90, phase: 1)) == nil)
    let tap = makeTestGesture(kind: 23, phase: 1)
    tap.type = CGEventType(rawValue: 30)!
    tap.setIntegerValueField(CGEventField(rawValue: 123)!, value: 5)
    #expect(source.capture(tap) == nil)
    for count in [0, NativeGesture.maximumSize + 1] {
      let bad = Data(repeating: 0, count: count)
      #expect(NativeGesture(bad) == nil)
      let bytes = try JSONEncoder().encode(bad)
      #expect(throws: DecodingError.self) {
        try JSONDecoder().decode(NativeGesture.self, from: bytes)
      }
    }
  }
}
