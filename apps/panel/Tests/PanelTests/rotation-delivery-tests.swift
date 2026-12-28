import AppKit
import LinkKit
import Testing

@testable import Panel

@Suite @MainActor struct RotationDeliveryTests {
  private func packet(_ phase: Int64, _ degrees: Double = 0) throws -> NativeGesture {
    let e = makeTestGesture(kind: 5, phase: phase)
    e.setDoubleValueField(CGEventField(rawValue: 114)!, value: degrees)
    return try #require(NativeGestureSource().capture(e))
  }

  @Test func reversalsInOneReadSurviveUntilTheTerminalPhase() async throws {
    for terminal: Int64 in [4, 8] {
      var events = [CGEvent]()
      let receiver = NativeGestureReceiver(rotationInterval: .milliseconds(8)) { events.append($0) }
      for gesture in try [packet(1), packet(2, 5), packet(2, -5), packet(terminal)] {
        #expect(receiver.receive(gesture, at: .zero))
      }
      let deadline = ContinuousClock.now.advanced(by: .seconds(2))
      while events.count < 4, ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(5))
      }
      try #require(events.count == 4)
      let changes = events.compactMap { NSEvent(cgEvent: $0) }
      #expect(
        changes.map(\.phase) == [.began, .changed, .changed, terminal == 4 ? .ended : .cancelled])
      #expect(changes.map(\.rotation) == [0, 5, -5, 0])
      #expect(events[2].timestamp >= events[1].timestamp + 8_000_000)
      #expect(events[2].timestamp >= events[0].timestamp + 24_000_000)
      receiver.cancel(at: .zero)
      #expect(events.count == 4)
    }
  }

  @Test(arguments: [false, true])
  func nextGestureInSameReadPreservesCompletedReversal(pinch: Bool) async throws {
    var events = [CGEvent]()
    let receiver = NativeGestureReceiver(rotationInterval: .milliseconds(8)) { events.append($0) }
    for gesture in try [packet(1), packet(2, 5), packet(2, -5), packet(4)] {
      #expect(receiver.receive(gesture, at: .zero))
    }
    for (phase, delta) in [(1, 0.0), (2, -0.125), (2, 0.125), (4, 0.0)] {
      let event = makeTestGesture(kind: pinch ? 8 : 5, phase: Int64(phase))
      event.setDoubleValueField(CGEventField(rawValue: pinch ? 113 : 114)!, value: delta)
      let gesture = try #require(NativeGestureSource().capture(event))
      #expect(receiver.receive(gesture, at: .zero))
    }
    let deadline = ContinuousClock.now.advanced(by: .seconds(2))
    while events.count < 8, ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(5))
    }
    try #require(events.count == 8)
    let received = events.compactMap { NSEvent(cgEvent: $0) }
    #expect(
      received.map(\.phase) == [
        .began, .changed, .changed, .ended, .began, .changed, .changed, .ended,
      ])
    #expect(received.prefix(4).map(\.rotation) == [0, 5, -5, 0])
    #expect(received.suffix(4).allSatisfy { $0.type == (pinch ? .magnify : .rotate) })
    #expect(events[2].timestamp >= events[1].timestamp + 8_000_000)
    if !pinch { #expect(events[6].timestamp >= events[5].timestamp + 8_000_000) }
  }

  @Test(arguments: [-0.125, 0.125])
  func followingRotationPreservesEachFlushedZoomFactor(_ second: Double) async throws {
    var output = [CGEvent]()
    let receiver = NativeGestureReceiver(
      pinchInterval: .milliseconds(8), rotationInterval: .milliseconds(8), isPreview: { false },
      deliver: { output.append($0) })
    func pinch(_ phase: Int64, _ value: Double = 0) throws {
      let event = makeTestGesture(kind: 8, phase: phase)
      event.setDoubleValueField(CGEventField(rawValue: 113)!, value: value)
      let gesture = try #require(NativeGestureSource().capture(event))
      #expect(receiver.receive(gesture, at: .zero))
    }
    try pinch(1)
    try await Task.sleep(for: .milliseconds(20))
    try pinch(2, 0.125)
    try pinch(2, second)
    try pinch(4)
    for gesture in try [packet(1), packet(2, 5), packet(2, -5), packet(4)] {
      #expect(receiver.receive(gesture, at: .zero))
    }
    let deadline = ContinuousClock.now.advanced(by: .seconds(2))
    while output.count < 8, ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(5))
    }
    try #require(output.count == 8)
    let events = output.compactMap { NSEvent(cgEvent: $0) }
    #expect(events.prefix(4).map(\.phase) == [.began, .changed, .changed, .ended])
    let factors = events.prefix(4).map { Double($0.magnification) }
    #expect(factors == [0, 0.125, second, 0])
    #expect(events.suffix(4).map(\.rotation) == [0, 5, -5, 0])
    #expect(output[2].timestamp >= output[1].timestamp + 8_000_000)
    #expect(output[3].timestamp >= output[2].timestamp + 8_000_000)
    #expect(output[6].timestamp >= output[5].timestamp + 8_000_000)
    #expect(output[6].timestamp >= output[4].timestamp + 16_000_000)
  }

  @Test func exitDuringFollowingRotationCancelsOnlyTheNewMotion() throws {
    var events = [CGEvent]()
    let receiver = NativeGestureReceiver(rotationInterval: .seconds(10)) { events.append($0) }
    for gesture in try [packet(1), packet(2, 5), packet(2, -5), packet(4), packet(1), packet(2, 6)]
    {
      #expect(receiver.receive(gesture, at: .zero))
    }
    receiver.cancel(at: .zero)
    let received = events.compactMap { NSEvent(cgEvent: $0) }
    #expect(received.map(\.phase) == [.began, .changed, .changed, .ended, .began, .cancelled])
    #expect(received.map(\.rotation) == [0, 5, -5, 0, 0, 0])
  }

  @Test func onlyOppositeChangesWaitAndTheBacklogIsBounded() throws {
    var output = [CGEvent]()
    let receiver = NativeGestureReceiver(rotationInterval: .seconds(10)) { output.append($0) }
    let angles: [Double] = [-6, -4, 0, 2, 3, -1, 5, -5, 4, -4, 8]
    _ = receiver.receive(try packet(1), at: .zero)
    for (i, angle) in angles.enumerated() {
      _ = receiver.receive(try packet(2, angle), at: .zero)
      if i < 3 { #expect(output.count == i + 2) }
      if i == 3 { #expect(output.count == 4) }
      #expect(output.count >= i + 2 - 4)
    }
    _ = receiver.receive(try packet(4), at: .zero)
    receiver.finishRotation()
    #expect(
      output.compactMap { NSEvent(cgEvent: $0).map { Double($0.rotation) } } == [0] + angles + [0])
  }

  @Test func aClickDoesNotOvertakeAnAlreadyCompletedRotation() throws {
    var output = [CGEvent]()
    let receiver = NativeGestureReceiver(rotationInterval: .seconds(10)) { output.append($0) }
    let pointer = RemotePointer(
      gestures: receiver, bounds: { CGRect(x: 0, y: 0, width: 600, height: 400) },
      post: { output.append($0) })
    pointer.enter(at: 0.5, from: .full)
    defer { pointer.release() }
    output.removeAll()
    for gesture in try [packet(1), packet(2, -7), packet(2, 7), packet(4)] {
      pointer.gesture(gesture)
    }
    try #require(output.count == 2)
    pointer.button(false, down: true, count: 1)
    let events = output.compactMap { NSEvent(cgEvent: $0) }
    #expect(events.map(\.type) == [.rotate, .rotate, .rotate, .rotate, .leftMouseDown])
    #expect(events.prefix(4).map(\.phase) == [.began, .changed, .changed, .ended])
  }

  @Test func compressedClickFollowsBothSidesOfTheReversal() async throws {
    var output = [CGEvent]()
    var times = [ContinuousClock.Instant]()
    func capture(_ event: CGEvent) {
      times.append(.now)
      output.append(event)
    }
    let receiver = NativeGestureReceiver(rotationInterval: .milliseconds(6), deliver: capture)
    let pointer = RemotePointer(
      gestures: receiver, bounds: { CGRect(x: 0, y: 0, width: 600, height: 400) },
      post: capture)
    pointer.enter(at: 0.5, from: .full)
    defer { pointer.release() }
    output.removeAll()
    times.removeAll()
    for gesture in try [packet(1), packet(2, -7), packet(2, 7), packet(4)] {
      pointer.gesture(gesture)
    }
    pointer.button(false, down: true, count: 1)
    pointer.button(false, down: false, count: 1)
    let limit = ContinuousClock.now.advanced(by: .seconds(2))
    while output.count < 6, ContinuousClock.now < limit {
      try await Task.sleep(for: .milliseconds(5))
    }
    try #require(output.count == 6)
    let events = output.compactMap { NSEvent(cgEvent: $0) }
    #expect(events.prefix(4).map(\.rotation) == [0, -7, 7, 0])
    #expect(events.suffix(2).map(\.type) == [.leftMouseDown, .leftMouseUp])
    #expect(output[2].timestamp >= output[1].timestamp + 6_000_000)
    #expect(times[4] >= times[3])
    #expect(times[4] - times[1] >= .milliseconds(6))
  }

  @Test func pendingPressNeverFollowsAnEdgeReturnOrMovesWithADrag() async throws {
    for leave in [false, true] {
      var output = [CGEvent]()
      let receiver = NativeGestureReceiver(rotationInterval: .milliseconds(6)) { output.append($0) }
      let pointer = RemotePointer(
        gestures: receiver, bounds: { CGRect(x: 0, y: 0, width: 600, height: 400) },
        post: { output.append($0) })
      pointer.enter(at: 0.5, from: .full)
      output.removeAll()
      for gesture in try [packet(1), packet(2, -7), packet(2, 7), packet(4)] {
        pointer.gesture(gesture)
      }
      pointer.button(false, down: true, count: 1)
      if leave {
        pointer.release()
        pointer.enter(at: 0.5, from: .full)
      } else {
        _ = pointer.move(30, 0)
        pointer.button(false, down: false, count: 1)
      }
      try await Task.sleep(for: .milliseconds(50))
      let mouse = output.filter { $0.type.rawValue < 10 }
      if leave {
        #expect(mouse.map(\.type) == [.mouseMoved])
      } else {
        #expect(mouse.map(\.type) == [.leftMouseDown, .leftMouseDragged, .leftMouseUp])
        #expect(mouse.map { $0.location.x } == [12, 42, 42])
      }
      pointer.release()
    }
  }

  @Test func releasingModifiersDropsOnlyAnUnsentModifiedClick() async throws {
    for modified in [false, true] {
      var output = [CGEvent]()
      let receiver = NativeGestureReceiver(rotationInterval: .milliseconds(6)) { output.append($0) }
      let pointer = RemotePointer(
        gestures: receiver, bounds: { CGRect(x: 0, y: 0, width: 600, height: 400) },
        post: { output.append($0) })
      pointer.enter(at: 0.5, from: .full)
      if modified { pointer.key(56, down: true, mask: 0, repeating: false) }
      output.removeAll()
      for gesture in try [packet(1), packet(2, -7), packet(2, 7), packet(4)] {
        pointer.gesture(gesture)
      }
      pointer.button(false, down: true, count: 1)
      pointer.releaseKeyboard()
      pointer.button(false, down: false, count: 1)
      try await Task.sleep(for: .milliseconds(60))
      pointer.release()
      let types = output.map(\.type).filter { $0.rawValue <= 12 }
      #expect(types == (modified ? [.flagsChanged] : [.leftMouseDown, .leftMouseUp]))
      #expect(pointer.mediaModifiers.isEmpty)
    }
  }

  @Test func edgeReturnDropsPendingMotionAndCancelsOnlyAnOpenRotation() async throws {
    for ended in [false, true] {
      var output = [CGEvent]()
      let receiver = NativeGestureReceiver(rotationInterval: .milliseconds(40)) {
        output.append($0)
      }
      let pointer = RemotePointer(
        gestures: receiver, bounds: { CGRect(x: 0, y: 0, width: 600, height: 400) },
        post: { _ in })
      pointer.enter(at: 0.5, from: .full)
      for gesture in try [packet(1), packet(2, -3), packet(2, 3)] {
        pointer.gesture(gesture)
      }
      if ended { pointer.gesture(try packet(4)) }
      try #require(output.count == 2)
      pointer.release()
      pointer.enter(at: 0.5, from: .full)
      try await Task.sleep(for: .milliseconds(165))
      let events = output.compactMap { NSEvent(cgEvent: $0) }
      if ended {
        #expect(events.map(\.phase) == [.began, .changed, .changed, .ended])
        #expect(events.map(\.rotation) == [0, -3, 3, 0])
      } else {
        #expect(events.map(\.phase) == [.began, .changed, .cancelled])
        #expect(events.map(\.rotation) == [0, -3, 0])
      }
      pointer.release()
    }
  }
}
