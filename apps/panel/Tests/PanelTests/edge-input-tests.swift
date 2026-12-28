import AppKit
import CoreGraphics
import Foundation
import IOKit.hidsystem
import LinkKit
import Testing

@testable import Panel

private let remoteArea = CGRect(x: -300, y: 90, width: 901, height: 601)

@Test(arguments: Edge.allCases)
func returnUsesWholeOppositeSide(_ edge: Edge) throws {
  var cursor = RemoteCursor()
  for fraction in [0.0, 0.25, 0.5, 0.75, 1.0] {
    cursor.enter(
      at: edge.remote(edge.home(fraction)), from: edge, in: remoteArea, now: .now - .seconds(1))
    let returnedValue: Double?
    if edge.isVertical {
      #expect((cursor.point.y > remoteArea.midY) == (edge == .top))
      let outward = edge == .top ? 1 : -1
      #expect(cursor.move(0, -100 * outward, in: remoteArea) == nil)
      returnedValue = cursor.move(0, 200 * outward, in: remoteArea)
    } else {
      #expect((cursor.point.x > remoteArea.midX) == edge.isLeft)
      let outward = edge.isLeft ? 1 : -1
      #expect(cursor.move(-100 * outward, 0, in: remoteArea) == nil)
      returnedValue = cursor.move(200 * outward, 0, in: remoteArea)
    }
    let returned = try #require(returnedValue)
    #expect(returned == fraction)
    #expect(edge.home(returned) == edge.home(fraction))
  }
}

@Test(arguments: Edge.allCases)
func entryCannotImmediatelyBounceBack(_ edge: Edge) {
  let entry = ContinuousClock.now
  let outward = edge.isLeft || edge == .top ? 1 : -1
  let dx = edge.isVertical ? 0 : outward
  let dy = edge.isVertical ? outward : 0
  var cursor = RemoteCursor()
  cursor.enter(at: 0.5, from: edge, in: remoteArea, now: entry)
  let start = cursor.point
  let inwardX = edge.isVertical ? 9 : -dx * 8
  let inwardY = edge.isVertical ? -dy * 8 : 6
  #expect(cursor.move(inwardX, inwardY, in: remoteArea, now: entry) == nil)
  #expect(cursor.point.x == start.x + CGFloat(inwardX))
  #expect(cursor.point.y == start.y + CGFloat(inwardY))
  for ms in [0, 12, 114, 199] {
    let now = entry + .milliseconds(ms)
    #expect(cursor.move(720 * dx, 720 * dy, in: remoteArea, now: now) == nil)
  }
  let ready = entry + .milliseconds(200)
  #expect(cursor.move(4 * dx, 4 * dy, in: remoteArea, now: ready) == nil)
  #expect(cursor.move(dx, dy, in: remoteArea, now: ready) == 0.51)

  cursor.enter(at: 0.5, from: edge, in: remoteArea, now: ready)
  #expect(cursor.move(720 * dx, 720 * dy, in: remoteArea, now: ready) == nil)
}

@Test(arguments: [Edge.top, .bottom])
func verticalReturnIgnoresDraggingAndLateralMotion(_ edge: Edge) {
  var cursor = RemoteCursor()
  cursor.enter(at: 0.5, from: edge, in: remoteArea, now: .now - .seconds(1))
  let sign = edge == .top ? 1 : -1
  _ = cursor.press(right: false, down: true, count: 1)
  #expect(cursor.move(0, sign * 200, in: remoteArea) == nil)
  _ = cursor.press(right: false, down: false, count: 0)
  #expect(cursor.move(0, sign * 4, in: remoteArea) == nil)
  #expect(cursor.move(90, sign * 4, in: remoteArea) == nil)
  #expect(cursor.move(0, sign * 1, in: remoteArea) == nil)
  #expect(cursor.move(0, sign * 4, in: remoteArea) == 0.6)
}

@Test func cursorResistsJitterAndEdgeDrags() throws {
  var cursor = RemoteCursor()
  cursor.enter(at: 0.5, from: .upper, in: remoteArea, now: .now - .seconds(1))
  let leftValue = cursor.press(right: false, down: true, count: 2)
  let left = try #require(leftValue)
  #expect(cursor.press(right: false, down: true, count: 1) == nil)
  #expect(cursor.move(-2000, -1000, in: remoteArea) == nil)
  #expect(cursor.point == remoteArea.origin)
  let rightValue = cursor.press(right: true, down: true, count: 1)
  let right = try #require(rightValue)
  #expect(right.number != left.number)
  let upValue = cursor.press(right: false, down: false, count: 0)
  let up = try #require(upValue)
  #expect(up.number == left.number && up.count == 2)
  #expect(cursor.move(-10, 0, in: remoteArea) == nil)
  _ = cursor.press(right: true, down: false, count: 0)
  #expect(cursor.buttons.isEmpty)
  #expect(cursor.move(-3, 0, in: remoteArea) == nil)
  #expect(cursor.move(-3, 150, in: remoteArea) == nil)
  #expect(cursor.move(-3, 0, in: remoteArea) == nil)
  #expect(cursor.move(-2, 0, in: remoteArea) == 0.25)
}

@Test func independentModifierReleasesAndKeyRepeats() throws {
  var keyboard = RemoteKeys()
  let shift = CGEventFlags.maskShift
  let rightOnly = CGEventFlags(rawValue: shift.rawValue | UInt64(NX_DEVICERSHIFTKEYMASK))
  #expect(RemotePointer.modifierDown(56, flags: rightOnly) == false)
  #expect(RemotePointer.modifierDown(60, flags: rightOnly) == true)
  #expect(RemotePointer.modifierDown(56, flags: shift) == true)
  #expect(RemotePointer.modifierDown(12, flags: shift) == nil)

  _ = keyboard.change(56, down: true, mask: 0, repeating: false)
  _ = keyboard.change(60, down: true, mask: 0, repeating: false)
  let releaseValue = keyboard.change(56, down: false, mask: 0, repeating: false)
  let release = try #require(releaseValue)
  #expect(release.modifier && release.flags == rightOnly)
  #expect(keyboard.change(12, down: true, mask: 0, repeating: true) == nil)
  let keyValue = keyboard.change(
    12, down: true, mask: CGEventFlags.maskNumericPad.rawValue, repeating: false)
  let key = try #require(keyValue)
  #expect(key.flags.contains(.maskNumericPad))
  #expect(!keyboard.flags.contains(.maskNumericPad))
  #expect(keyboard.change(12, down: true, mask: 0, repeating: true)?.repeating == true)
  #expect(keyboard.change(12, down: true, mask: 0, repeating: false) == nil)
  #expect(keyboard.change(128, down: true, mask: 0, repeating: false) == nil)

  let releases = keyboard.release()
  #expect(releases.map(\.code) == [12, 60])
  #expect(releases.allSatisfy { !$0.down && !$0.repeating })
  #expect(releases.first?.flags == rightOnly)
  #expect(releases.last?.flags == CGEventFlags())
  #expect(keyboard.release().isEmpty)
  #expect(keyboard.change(12, down: false, mask: 0, repeating: false) == nil)
}

@Test func scrollingPreservesPixelsAndUsesLinesWhenNeeded() {
  #expect(RemotePointer.scrollPoints(points: -6, fixed: 3, lines: 4, continuous: true) == -6)
  #expect(RemotePointer.scrollPoints(points: 0, fixed: 2.5, lines: 0, continuous: true) == 3)
  #expect(RemotePointer.scrollPoints(points: 0, fixed: -1.5, lines: 0, continuous: false) == -15)
  #expect(RemotePointer.scrollPoints(points: 0, fixed: 0, lines: 3, continuous: false) == 30)
  #expect(RemotePointer.scrollPoints(points: 0, fixed: .nan, lines: 0, continuous: false) == 0)
  #expect(RemotePointer.scrollPoints(points: .max, fixed: 0, lines: 0, continuous: false) == 4096)
}

@Test func scrollPhasesSurviveTransmissionWithZeroDeltaBoundaries() throws {
  let samples = [
    ScrollPacket(x: 0, y: 0, phase: 128),
    ScrollPacket(x: 0, y: 0, phase: 1),
    ScrollPacket(x: -63, y: 2, phase: 2),
    ScrollPacket(x: 0, y: 0, phase: 4),
    ScrollPacket(x: -24, y: 0, momentum: 1),
    ScrollPacket(x: -6, y: 0, momentum: 2),
    ScrollPacket(x: 0, y: 0, momentum: 3),
    ScrollPacket(x: 0, y: 0, phase: 8),
  ]
  for sample in samples {
    let original = try #require(
      CGEvent(
        scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(sample.y),
        wheel2: Int32(sample.x), wheel3: 0))
    original.setIntegerValueField(.scrollWheelEventScrollPhase, value: sample.phase)
    original.setIntegerValueField(.scrollWheelEventMomentumPhase, value: sample.momentum)
    let packet = try #require(RemotePointer.scrollPacket(original))
    #expect(packet == sample)
    var bytes = try JSONEncoder().encode(Message.scroll(packet))
    bytes.append(10)
    var buffer = FrameBuffer()
    let messages = try buffer.receive(bytes)
    #expect(messages == [.scroll(sample)])
    let event = try #require(packet.event(source: nil))
    #expect(event.getIntegerValueField(.scrollWheelEventIsContinuous) == 1)
    #expect(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == sample.y)
    #expect(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2) == sample.x)
    #expect(event.getIntegerValueField(.scrollWheelEventScrollPhase) == sample.phase)
    #expect(event.getIntegerValueField(.scrollWheelEventMomentumPhase) == sample.momentum)
  }
}

@Test func wheelScrollRetainsBothAxesWithoutGestureMarkers() throws {
  let wheel = try #require(
    CGEvent(
      scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: 3, wheel2: -2, wheel3: 0))
  wheel.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: 0)
  wheel.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: 0)
  wheel.setIntegerValueField(.scrollWheelEventIsContinuous, value: 0)
  let packet = try #require(RemotePointer.scrollPacket(wheel))
  #expect(packet == ScrollPacket(x: -20, y: 30))
  #expect(packet.interruption == nil)
  let event = try #require(packet.event(source: nil))
  #expect(RemotePointer.scrollPacket(event) == packet)
}

@Test func rejectedScrollPacketsCannotCreateEvents() {
  let invalid = [
    ScrollPacket(x: 0, y: 0),
    ScrollPacket(x: 1, y: 0, phase: 3),
    ScrollPacket(x: 1, y: 0, momentum: 4),
    ScrollPacket(x: 1, y: 0, phase: -1),
    ScrollPacket(x: 1, y: 0, momentum: .max),
    ScrollPacket(x: 1, y: 0, phase: 2, momentum: 2),
    ScrollPacket(x: .min, y: 0),
    ScrollPacket(x: 0, y: .max),
  ]
  for packet in invalid {
    #expect(packet.event(source: nil) == nil)
  }
}

@Test func interruptionsCancelTentativeTouchesAndEndActiveScrollsOnce() {
  let cancel = ScrollPacket(x: 0, y: 0, phase: 8)
  let lift = ScrollPacket(x: 0, y: 0, phase: 4)
  let end = ScrollPacket(x: 0, y: 0, momentum: 3)
  #expect(ScrollPacket(x: 0, y: 0, phase: 128).interruption == cancel)
  for phase: Int64 in [1, 2] {
    #expect(ScrollPacket(x: -3, y: 7, phase: phase).interruption == lift)
  }
  for momentum: Int64 in [1, 2] {
    #expect(ScrollPacket(x: 0, y: 0, momentum: momentum).interruption == end)
  }
  #expect(ScrollPacket(x: 0, y: 0, phase: 4).interruption == nil)
  #expect(cancel.interruption == nil)
  #expect(end.interruption == nil)
}

@MainActor
private func deliveredScroll(_ samples: [ScrollPacket]) -> [ScrollPacket] {
  var delivered = [ScrollPacket]()
  let pointer = RemotePointer(
    gestures: NativeGestureReceiver(
      pages: PreviewPageTurn(active: { nil }, previewAt: { _ in nil }), deliver: { _ in }),
    bounds: { remoteArea },
    post: { if let sample = RemotePointer.scrollPacket($0) { delivered.append(sample) } })
  pointer.enter(at: 0.5, from: .full)
  for sample in samples { pointer.scroll(sample) }
  pointer.release()
  return delivered
}

@MainActor @Test(arguments: [true, false])
func completedPanKeepsLateMotionWithoutReopeningTheContact(vertical: Bool) {
  func movement(_ delta: Int, phase: Int64 = 0, momentum: Int64 = 0) -> ScrollPacket {
    ScrollPacket(x: vertical ? 0 : delta, y: vertical ? delta : 0, phase: phase, momentum: momentum)
  }
  let pan = [
    movement(0, phase: 1), movement(-25, phase: 2), movement(-35, phase: 2), movement(0, phase: 4),
  ]
  let late = movement(-35, phase: 2)
  let lift = movement(0, phase: 4)
  let start = movement(0, momentum: 1)
  let first = movement(-16, momentum: 2)
  let tail = movement(-28, momentum: 2)
  let stop = movement(0, momentum: 3)
  let trace = pan + [late, lift, start, first, start, tail, start, tail, stop]
  let expected = pan + [movement(-35), start, first, tail, tail, stop]
  #expect(deliveredScroll(trace) == expected)
  #expect(deliveredScroll(pan + [late]) == pan + [movement(-35)])
  #expect(
    deliveredScroll(pan + [late, lift, movement(5)] + pan) == pan + [movement(-35), movement(5)]
      + pan)
}

@MainActor @Test(arguments: [true, false])
func interruptedPanEndsBeforeReentryAndPreservesExplicitCancellation(vertical: Bool) {
  var delivered = [ScrollPacket]()
  let pointer = RemotePointer(
    gestures: NativeGestureReceiver(
      pages: PreviewPageTurn(active: { nil }, previewAt: { _ in nil }), deliver: { _ in }),
    bounds: { remoteArea },
    post: { if let sample = RemotePointer.scrollPacket($0) { delivered.append(sample) } })
  let begin = ScrollPacket(x: vertical ? 0 : 21, y: vertical ? -21 : 0, phase: 1)
  let change = ScrollPacket(x: vertical ? 0 : 14, y: vertical ? -14 : 0, phase: 2)
  let lift = ScrollPacket(x: 0, y: 0, phase: 4)
  let cancel = ScrollPacket(x: 0, y: 0, phase: 8)
  for current in [[begin], [begin, change]] {
    delivered.removeAll()
    pointer.enter(at: 0.5, from: .full)
    for sample in current { pointer.scroll(sample) }
    pointer.release()
    pointer.release()
    pointer.enter(at: 0.5, from: .full)
    pointer.scroll(begin)
    pointer.scroll(cancel)
    pointer.release()
    #expect(delivered == current + [lift, begin, cancel])
  }
}

@MainActor @Test
func repeatedMomentumMarkersKeepMovementAndEndExactlyOnce() {
  let start = ScrollPacket(x: -4, y: 3, momentum: 1)
  let update = ScrollPacket(x: -4, y: 3, momentum: 2)
  let end = ScrollPacket(x: 0, y: 0, momentum: 3)
  let wheel = ScrollPacket(x: 0, y: 10)
  #expect(deliveredScroll([start, start, wheel, update]) == [start, update, wheel, update, end])
  #expect(deliveredScroll([start, end, end, start, end]) == [start, end, start, end])
  let clean = [
    ScrollPacket(x: 0, y: 0, phase: 128), ScrollPacket(x: 2, y: 0, phase: 1),
    ScrollPacket(x: 0, y: 3, phase: 2), ScrollPacket(x: 1, y: 1, phase: 4), start, update, end,
  ]
  #expect(deliveredScroll(clean + clean) == clean + clean)
}

@MainActor @Test
func lateMomentumCannotReopenAnEndedStream() {
  let begin = ScrollPacket(x: 0, y: 0, momentum: 1)
  let end = ScrollPacket(x: 0, y: 0, momentum: 3)
  let late = ScrollPacket(x: -4, y: 3, momentum: 2)
  let expected = [begin, end, ScrollPacket(x: -4, y: 3)]
  #expect(deliveredScroll([begin, end, late]) == expected)
  #expect(deliveredScroll([begin, end, late, end]) == expected)
  let fresh = [begin, late, end]
  #expect(deliveredScroll([begin, end, late, end] + fresh) == expected + fresh)
  #expect(deliveredScroll([begin, end, ScrollPacket(x: 0, y: 0, momentum: 2)]) == [begin, end])
}

@MainActor @Test(arguments: [true, false])
func newPanClosesPriorMomentumWithoutLosingItsOwnLift(tentative: Bool) {
  let coast = ScrollPacket(x: 0, y: -9, momentum: 1)
  let tail = ScrollPacket(x: -3, y: -5, momentum: 2)
  let stop = ScrollPacket(x: 0, y: 0, momentum: 3)
  let possible = ScrollPacket(x: 0, y: 0, phase: 128)
  let begin = ScrollPacket(x: 2, y: 0, phase: 1)
  let change = ScrollPacket(x: 15, y: 0, phase: 2)
  let lift = ScrollPacket(x: 0, y: 0, phase: 4)
  let prior = tentative ? [coast, tail, possible] : [coast, tail]
  let expected = prior + [stop, begin, change]
  #expect(deliveredScroll(prior + [begin, stop, change, lift]) == expected + [lift])
  #expect(deliveredScroll(prior + [begin, stop, change]) == expected + [lift])
  #expect(deliveredScroll(prior + [begin, change, lift]) == expected + [lift])
  let late = ScrollPacket(x: -3, y: -5)
  let next = [change, lift, coast, tail, stop]
  #expect(
    deliveredScroll(prior + [begin, tail, stop] + next) == prior + [stop, begin, late] + next)
}

@MainActor @Test
func tentativeContactAndMomentumCanFinishIndependently() {
  let coast = ScrollPacket(x: 1, y: 0, momentum: 1)
  let possible = ScrollPacket(x: 0, y: 0, phase: 128)
  let tail = ScrollPacket(x: 1, y: 0, momentum: 2)
  let stop = ScrollPacket(x: 0, y: 0, momentum: 3)
  let cancel = ScrollPacket(x: 0, y: 0, phase: 8)
  let overlap = [coast, possible, tail]
  let pan = [ScrollPacket(x: 0, y: 1, phase: 1), ScrollPacket(x: 0, y: 0, phase: 4)]
  let normal = overlap + [stop] + pan
  #expect(deliveredScroll(normal) == normal)
  #expect(deliveredScroll(overlap + [cancel, stop]) == overlap + [cancel, stop])
  #expect(deliveredScroll(overlap + [stop, cancel]) == overlap + [stop, cancel])
  #expect(deliveredScroll(overlap) == overlap + [stop, cancel])
}

@Test func abuttingDisplaysKeepBothDirectionsLocal() throws {
  let left = CGRect(x: -1200, y: 0, width: 1200, height: 901)
  let right = CGRect(x: 0, y: 0, width: 1440, height: 901)
  for displays in [[left, right], [right, left]] {
    #expect(SourceEdge.match(point: CGPoint(x: -1, y: 500), dx: 2, displays: displays) == nil)
    #expect(SourceEdge.match(point: CGPoint(x: 0, y: 500), dx: -2, displays: displays) == nil)
    let outerLeft = try #require(
      SourceEdge.match(point: CGPoint(x: -1200, y: 450), dx: -2, displays: displays))
    #expect(outerLeft.area == left && outerLeft.edge == .left && outerLeft.fraction == 0.5)
    let outerRight = try #require(
      SourceEdge.match(point: CGPoint(x: 1439.5, y: 900), dx: 2, displays: displays))
    #expect(outerRight.area == right && outerRight.edge == .full && outerRight.fraction == 1)
  }
}

@Test func offsetDisplaysLeaveExposedSegmentsUsable() throws {
  let high = CGRect(x: 0, y: -300, width: 900, height: 1001)
  let low = CGRect(x: 900, y: 0, width: 800, height: 901)
  let displays = [high, low]
  let upper = try #require(
    SourceEdge.match(point: CGPoint(x: 899, y: -50), dx: 1, displays: displays))
  #expect(upper.fraction == 0.25 && upper.edge == .full && upper.area == high)
  #expect(SourceEdge.match(point: CGPoint(x: 899, y: 0), dx: 1, displays: displays) == nil)
  #expect(SourceEdge.match(point: CGPoint(x: 900, y: 700), dx: -1, displays: displays) == nil)
  let lower = try #require(
    SourceEdge.match(point: CGPoint(x: 900, y: 701), dx: -1, displays: displays))
  #expect(lower.edge == .left && lower.area == low && lower.fraction == 701.0 / 900.0)
}

@Test func sourceRequiresOutwardMotionOnTheOutermostPixel() {
  let display = CGRect(x: 0, y: 0, width: 100, height: 100)
  let displays = [display, display]
  #expect(SourceEdge.match(point: .zero, dx: -1, displays: displays)?.fraction == 0)
  #expect(SourceEdge.match(point: .zero, dx: 0, displays: displays) == nil)
  #expect(SourceEdge.match(point: .zero, dx: 1, displays: displays) == nil)
  #expect(SourceEdge.match(point: CGPoint(x: 98, y: 1), dx: 10, displays: displays) == nil)
  #expect(SourceEdge.match(point: CGPoint(x: 99, y: -1), dx: 1, displays: displays) == nil)
  #expect(SourceEdge.match(point: CGPoint(x: 99, y: 100), dx: 1, displays: displays) == nil)
  #expect(SourceEdge.match(point: CGPoint(x: 99, y: 99), dx: -1, displays: displays) == nil)
}

@Test func escapeIsAnOrdinaryRemoteKeystroke() {
  var keys = RemoteKeys()
  let pressed = keys.change(53, down: true, mask: 0, repeating: false)
  let released = keys.change(53, down: false, mask: 0, repeating: false)
  #expect(pressed?.code == 53 && pressed?.down == true)
  #expect(released?.code == 53 && released?.down == false)
  #expect(keys.release().isEmpty)
}

@Test func verticalEdgesUseOnlyExposedSegmentsOnOffsetDisplays() throws {
  let top = CGRect(x: -300, y: -600, width: 901, height: 600)
  let bottom = CGRect(x: 0, y: 0, width: 1201, height: 600)
  for displays in [[top, bottom], [bottom, top]] {
    #expect(SourceEdge.match(point: CGPoint(x: 1, y: -1), dx: 0, dy: 2, displays: displays) == nil)
    #expect(
      SourceEdge.match(point: CGPoint(x: 600, y: 0), dx: 0, dy: -2, displays: displays) == nil)
    let above = try #require(
      SourceEdge.match(point: CGPoint(x: 900, y: 0), dx: 0, dy: -2, displays: displays))
    #expect(above.area == bottom && above.edge == .top && above.fraction == 0.75)
    let below = try #require(
      SourceEdge.match(point: CGPoint(x: -75, y: -1), dx: 0, dy: 2, displays: displays))
    #expect(below.area == top && below.edge == .bottom && below.fraction == 0.25)
    #expect(above.edge.position(above.fraction, in: bottom, inset: 28) == CGPoint(x: 900, y: 28))
    #expect(below.edge.position(below.fraction, in: top, inset: 28) == CGPoint(x: -75, y: -29))
  }
}

@Test func verticalHandoffRequiresOutwardMotionAndUsesDominantAxisAtCorner() {
  let area = CGRect(x: 0, y: 0, width: 101, height: 101)
  let centerTop = CGPoint(x: 50, y: 0)
  #expect(SourceEdge.match(point: centerTop, dx: 0, dy: 3, displays: [area]) == nil)
  #expect(SourceEdge.match(point: centerTop, dx: 4, dy: -1, displays: [area]) == nil)
  #expect(SourceEdge.match(point: CGPoint(x: 50, y: 1), dx: 0, dy: -3, displays: [area]) == nil)
  #expect(SourceEdge.match(point: .zero, dx: -1, dy: -3, displays: [area])?.edge == .top)
  #expect(SourceEdge.match(point: .zero, dx: -3, dy: -1, displays: [area])?.edge == .left)
  #expect(SourceEdge.match(point: .zero, dx: -3, dy: -3, displays: [area])?.edge == .left)
}

@Test @MainActor func dropZonesStayOnTheSourceDisplay() {
  let display = CGRect(x: -1700, y: -900, width: 1300, height: 800)
  for edge in Edge.allCases {
    for point in [display.origin, CGPoint(x: display.maxX, y: display.maxY)] {
      let frame = EdgeDrop.frame(in: display, at: point, edge: edge)
      #expect(display.contains(frame))
      if edge.isVertical {
        #expect(edge == .top ? frame.maxY == display.maxY : frame.minY == display.minY)
      } else {
        #expect(edge == .left ? frame.minX == display.minX : frame.maxX == display.maxX)
      }
    }
  }
}

@Test @MainActor func dragChangesDestinationAcrossTheHalfwayPoint() {
  let drop = EdgeDrop()
  var first = TrustedPeer(id: UUID(), name: "First", receiving: false, enabled: true)
  first.edge = .upper
  first.input = true
  var second = TrustedPeer(id: UUID(), name: "Second", receiving: false, enabled: true)
  second.edge = .lower
  second.input = true
  drop.move(to: first)
  #expect(drop.destination == first)
  drop.move(to: second)
  #expect(drop.destination == second)
  second.edge = .left
  drop.check([first, second])
  #expect(drop.destination == nil)
}

@Test @MainActor func leavingTheEdgeBeforePresentationCancelsTheDropTarget() {
  let drop = EdgeDrop()
  let peer = TrustedPeer(id: UUID(), name: "Air", receiving: false, enabled: true)
  drop.move(to: peer)
  #expect(drop.destination == peer)
  drop.move(to: nil)
  #expect(drop.destination == nil)
}

@Test @MainActor func mouseUpBeforePresentationLetsTheSameRouteStartFresh() {
  let drop = EdgeDrop()
  let peer = TrustedPeer(id: UUID(), name: "Air", receiving: false, enabled: true)
  drop.move(to: peer)
  drop.release()
  #expect(drop.destination == nil)
  drop.move(to: peer)
  #expect(drop.destination == peer)
  drop.release()
  #expect(drop.destination == nil)
}

@Test @MainActor func onlyTheLastDropRouteIsCheckedAndClearsIfUnavailable() async throws {
  let drop = EdgeDrop()
  let first = TrustedPeer(id: UUID(), name: "Air", receiving: false, enabled: true)
  let second = TrustedPeer(id: UUID(), name: "Mini", receiving: false, enabled: true)
  var checked = [UUID]()
  drop.share = { id in
    checked.append(id)
    return nil
  }
  drop.move(to: first)
  drop.move(to: second)
  drop.move(to: second)
  #expect(checked.isEmpty)
  for _ in 0..<100 {
    if !checked.isEmpty { break }
    try await Task.sleep(for: .milliseconds(10))
  }
  #expect(checked == [second.id])
  #expect(drop.destination == nil)
}

@Test @MainActor func pauseShortcutLeavesEscapeAndOtherChordsAlone() {
  let keys: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate]
  #expect(InputRelay.isPauseShortcut(51, flags: keys))
  #expect(!InputRelay.isPauseShortcut(53, flags: keys))
  #expect(!InputRelay.isPauseShortcut(53, flags: []))
  #expect(!InputRelay.isPauseShortcut(51, flags: [.maskCommand]))
  #expect(!InputRelay.isPauseShortcut(51, flags: keys.union(.maskShift)))
}

@Test @MainActor func mediaOnlyTapNeverSubscribesToRemoteInput() {
  let local = EventTap.eventMask(includeInput: false)
  let remote = EventTap.eventMask(includeInput: true)
  #expect(local == CGEventMask(NSEvent.EventTypeMask.systemDefined.rawValue))
  #expect(local & NativeGestureSource.eventMask == 0)
  #expect(remote & local == local)
  #expect(remote & NativeGestureSource.eventMask == NativeGestureSource.eventMask)
  for type in [CGEventType.keyDown, .keyUp, .flagsChanged, .mouseMoved, .scrollWheel] {
    #expect(remote & (1 << type.rawValue) != 0)
  }
}

@Test @MainActor func linkedMediaUsesOnlyTheControllingKeyboard() {
  let target = RemotePointer(bounds: { remoteArea }, post: { _ in })
  let relay = InputRelay(target: target)
  defer { relay.stop() }
  var secure = false
  relay.secureInput = { secure }
  let peer = UUID()
  relay.configure(routes: [], hosts: [peer], mediaKeys: false)
  var commands = [MediaAdjustment]()
  relay.media = { command, pressed, remote in
    #expect(pressed && remote)
    commands.append(command)
    return true
  }
  func key(_ code: UInt16, _ down: Bool) {
    relay.receive(.key(code, down, 0, false), from: peer)
  }
  func media(_ code: Int) { relay.receive(.media(code), from: peer) }
  relay.receive(.enter(0.5, .full), from: peer)
  relay.receive(.key(59, true, 0, false), from: UUID())
  media(2)
  key(59, true)
  media(3)
  key(56, true)
  media(2)
  key(61, true)
  media(2)
  media(1)
  key(59, false)
  media(3)
  key(56, false)
  media(0)
  key(61, false)
  media(7)
  #expect(
    commands.map(\.action) == [
      .brightnessUp, .contrastDown, .contrastUp, .contrastUp,
      .volumeDown, .brightnessDown, .volumeUp, .mute,
    ])
  #expect(commands.map(\.reverseFine) == [false, false, false, true, true, true, false, false])
  let steps = commands.dropLast().map {
    $0.action.step(fineBrightness: false, fineVolume: true, reverseFine: $0.reverseFine)
  }
  #expect(steps == [4, -4, 4, 1, -4, -1, 1].map { Double($0) / 64 })

  // A lock or return can swallow the physical key-up events.
  commands.removeAll()
  key(62, true)
  key(60, true)
  key(58, true)
  secure = true
  media(2)
  secure = false
  media(2)
  key(59, true)
  key(56, true)
  key(58, true)
  relay.receive(.leave(0.5), from: peer)
  relay.receive(.enter(0.5, .full), from: peer)
  media(3)
  #expect(commands.map(\.action) == [.brightnessUp, .brightnessDown])
  #expect(commands.allSatisfy { !$0.reverseFine })
}

@Test func mediaKeysDecodeBrightnessAndVolumeWithoutShortcutMapping() throws {
  for code in [0, 1, 2, 3, 7] {
    let press = try #require(LinkMediaKey(data: (code << 16) | 0xA00))
    #expect(press.code == code && press.down && !press.repeating)
    let repeated = try #require(LinkMediaKey(data: (code << 16) | 0xA01))
    #expect(repeated.down && repeated.repeating)
    let release = try #require(LinkMediaKey(data: (code << 16) | 0xB00))
    #expect(!release.down)
  }
  #expect(LinkMediaKey(data: (2 << 16) | 0xC00) == nil)
  #expect(LinkMediaKey(data: (16 << 16) | 0xA00) == nil)
}

@Test @MainActor func revokingInputEndsRemoteGesturesScrollAndKeys() throws {
  var outputs = [CGEvent]()
  var gestures = [CGEvent]()
  let receiver = NativeGestureReceiver(deliver: { gestures.append($0) })
  let target = RemotePointer(
    gestures: receiver, bounds: { remoteArea }, post: { outputs.append($0) })
  let relay = InputRelay(target: target)
  relay.secureInput = { false }
  let peer = UUID()
  var sent = [Message]()
  relay.send = { id, message in
    #expect(id == peer)
    sent.append(message)
  }
  var media = [ShortcutAction]()
  relay.media = { key, down, remote in
    guard down && remote else { return false }
    media.append(key.action)
    return true
  }
  let source = NativeGestureSource()
  let sample = makeTestGesture(kind: 8, phase: 1)
  let gesture = try #require(source.capture(sample))
  relay.receive(.enter(0.5, .full), from: peer)
  relay.receive(.gesture(gesture), from: peer)
  #expect(sent == [.leave(0.5)])
  #expect(outputs.isEmpty && gestures.isEmpty)
  relay.configure(routes: [], hosts: [peer], mediaKeys: false)
  relay.receive(.enter(0.5, .full), from: peer)
  #expect(relay.receiving == peer)
  relay.receive(.gesture(gesture), from: UUID())
  #expect(gestures.isEmpty)
  relay.receive(.gesture(gesture), from: peer)
  #expect(gestures.count == 1)
  #expect(outputs.map(\.type) == [.mouseMoved])
  relay.receive(.media(2), from: peer)
  relay.receive(.media(3), from: peer)
  relay.receive(.media(100), from: peer)
  #expect(media == [.brightnessUp, .brightnessDown])
  relay.receive(.key(12, true, 0, false), from: peer)
  relay.receive(.button(false, true, 1), from: peer)
  relay.receive(.scroll(ScrollPacket(x: 11, y: 0, phase: 1)), from: peer)
  relay.configure(routes: [], hosts: [], mediaKeys: false)
  #expect(relay.receiving == nil && !target.active)
  #expect(sent == [.leave(0.5), .leave(0.5)])
  relay.receive(.gesture(gesture), from: peer)
  relay.receive(.media(7), from: peer)
  relay.stop()
  #expect(media == [.brightnessUp, .brightnessDown])
  #expect(gestures.count == 2)
  #expect(gestures.last.flatMap { NSEvent(cgEvent: $0) }?.phase == .cancelled)
  #expect(
    outputs.map(\.type) == [
      .mouseMoved, .keyDown, .leftMouseDown, .scrollWheel, .scrollWheel, .leftMouseUp, .keyUp,
    ])
  #expect(
    outputs.compactMap(RemotePointer.scrollPacket) == [
      ScrollPacket(x: 11, y: 0, phase: 1), ScrollPacket(x: 0, y: 0, phase: 4),
    ])
}

@Test @MainActor func protectedKeysStayLocalAndRemoteOnlyLocksDoNotTypeLocally() {
  #expect(InputRelay.keyboardAction(localSecure: true, remoteSecure: false) == .local)
  #expect(InputRelay.keyboardAction(localSecure: true, remoteSecure: true) == .local)
  #expect(InputRelay.keyboardAction(localSecure: false, remoteSecure: true) == .suppress)
  #expect(InputRelay.keyboardAction(localSecure: false, remoteSecure: false) == .forward)
}

@Test(arguments: KeyboardLock.allCases)
@MainActor func secureInputKeepsPointerAndReleasesOnlyHeldKeys(_ lock: KeyboardLock) {
  var events = [CGEvent]()
  let target = RemotePointer(bounds: { remoteArea }, post: { events.append($0) })
  let relay = InputRelay(target: target)
  let peer = UUID()
  var secure = false
  var media = [ShortcutAction]()
  relay.secureInput = { secure }
  relay.media = { key, _, _ in
    media.append(key.action)
    return true
  }
  relay.configure(routes: [], hosts: [peer], mediaKeys: false)
  relay.receive(.enter(0.5, .full), from: peer)
  relay.receive(.key(56, true, 0, false), from: peer)
  relay.receive(.key(12, true, 0, false), from: peer)
  relay.receive(.button(false, true, 1), from: peer)
  events.removeAll()

  secure = lock.local
  if lock.remote { relay.updateKeyboard(localSecure: secure, securePeers: [peer]) }
  // A protected field can gain focus before the next status poll.
  relay.receive(.key(13, true, 0, false), from: peer)
  relay.receive(.key(56, true, 0, false), from: peer)
  relay.receive(.media(2), from: peer)
  relay.receive(.move(17, 0), from: peer)
  relay.receive(.button(false, false, 1), from: peer)
  relay.receive(.scroll(ScrollPacket(x: 0, y: 2)), from: peer)
  #expect(
    events.map(\.type) == [.keyUp, .flagsChanged, .leftMouseDragged, .leftMouseUp, .scrollWheel])
  #expect(events.suffix(3).allSatisfy { $0.flags.isEmpty })
  #expect(media.isEmpty)
  #expect(target.active && relay.receiving == peer)
  relay.receive(.leave(0.5), from: peer)
  events.removeAll()
  relay.receive(.enter(0.5, .full), from: peer)
  relay.receive(.button(false, true, 1), from: peer)
  relay.receive(.button(false, false, 1), from: peer)
  relay.receive(.key(12, true, 0, false), from: peer)
  #expect(events.map(\.type) == [.mouseMoved, .leftMouseDown, .leftMouseUp])

  secure = false
  relay.updateKeyboard(localSecure: false, securePeers: [])
  events.removeAll()
  relay.receive(.key(12, true, 0, true), from: peer)
  relay.receive(.key(12, true, 0, false), from: peer)
  relay.receive(.key(12, false, 0, false), from: peer)
  relay.receive(.media(2), from: peer)
  #expect(events.map(\.type) == [.keyDown, .keyUp])
  #expect(media == [.brightnessUp])
  relay.stop()
  #expect(relay.receiving == nil && !target.active)
}
