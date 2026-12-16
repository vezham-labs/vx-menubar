import AppKit
import Testing

@testable import Panel

@MainActor
extension DockSwipe {
  fileprivate mutating func forwarded(_ event: CGEvent, phase: Int64) -> Bool {
    var sent = false
    forward(event, phase: phase) { _ in sent = true }
    return sent
  }
}

@MainActor @Suite struct DockSwipeTests {
  private func event(_ phase: Int64, _ progress: Double, axis: Int64 = 2) -> CGEvent {
    let value = makeTestGesture(kind: 23, phase: phase)
    value.type = CGEventType(rawValue: 30)!
    value.setIntegerValueField(CGEventField(rawValue: 123)!, value: axis)
    value.setDoubleValueField(CGEventField(rawValue: 124)!, value: progress)
    return value
  }

  @Test func completedDownSwipeOpensAppWindowsOnlyOnce() throws {
    let source = NativeGestureSource()
    var toggles = 0
    var posted = [Int64]()
    let dock = DockSwipe(overviewVisible: { false }, toggleWindows: { toggles += 1 })
    let receiver = NativeGestureReceiver(dock: dock) {
      posted.append($0.getIntegerValueField(CGEventField(rawValue: 132)!))
    }
    for (phase, progress): (Int64, Double) in [(1, 0), (2, -0.3), (2, -1), (4, -1), (4, -1)] {
      let packet = try #require(source.capture(event(phase, progress)))
      #expect(receiver.receive(packet, at: .zero))
    }
    receiver.cancel(at: .zero)
    #expect(toggles == 1)
    #expect(posted == [1, 2, 8])
  }

  @Test func interruptionsAndReversalsCannotOpenWindows() throws {
    let source = NativeGestureSource()
    let dock = DockSwipe(
      overviewVisible: { false }, toggleWindows: { Issue.record("Unexpected switch") })
    let receiver = NativeGestureReceiver(dock: dock) { _ in }
    for (phase, value): (Int64, Double) in [
      (1, -0.6), (8, -1), (1, -0.7), (4, 0.4), (1, -0.1), (4, -0.1), (1, -0.8),
    ] {
      let packet = try #require(source.capture(event(phase, value)))
      #expect(receiver.receive(packet, at: .zero))
    }
    receiver.cancel(at: .zero)
    let stale = try #require(source.capture(event(4, -1)))
    #expect(receiver.receive(stale, at: .zero))
  }

  @Test func upwardSwipeClosesOnlyTheOverviewWeOpened() {
    var visible = false
    var count = 0
    var dock = DockSwipe(
      overviewVisible: { visible },
      toggleWindows: {
        count += 1
        visible.toggle()
      })
    for (phase, value): (Int64, Double) in [(1, -0.1), (4, -1), (1, 0.2), (8, 1), (1, 0.1), (4, 1)]
    {
      let forwarded = dock.forwarded(event(phase, value), phase: phase)
      #expect(forwarded == (value < 0))
    }
    #expect(count == 2)
    let next = dock.forwarded(event(1, 0.2), phase: 1)
    #expect(next)
  }

  @Test func interactiveAppExposeTracksProgressAndReversalsUntilRelease() {
    for last: Int64 in [4, 8] {
      var visible = false
      var posted = [Double]()
      var phases = [Int64]()
      var dock = DockSwipe(
        overviewVisible: { visible }, toggleWindows: { Issue.record("Double activation") })
      for (phase, value): (Int64, Double) in [
        (1, 0), (2, -0.125), (2, -0.75), (2, -0.5), (last, -0.5),
      ] {
        dock.forward(event(phase, value), phase: phase) {
          posted.append($0.getDoubleValueField(CGEventField(rawValue: 124)!))
          phases.append($0.getIntegerValueField(CGEventField(rawValue: 132)!))
          visible = true
        }
      }
      #expect(posted == [-0.125, -0.75, -0.5, -0.5])
      #expect(phases == [1, 2, 2, last])
      #expect(dock.forwarded(event(1, 0.1), phase: 1) == true)
    }
  }

  @Test func missionControlAvoidsWindowEnumeration() {
    var dock = DockSwipe(
      overviewVisible: {
        Issue.record("Unexpected query")
        return false
      }, toggleWindows: {})
    for phase: Int64 in [1, 2, 4] {
      #expect(dock.forwarded(event(phase, 0.5), phase: phase) == true)
    }
  }

  @Test func nativeExitAndSpacesStayInteractive() {
    var dock = DockSwipe(
      overviewVisible: { true }, toggleWindows: { Issue.record("Unexpected switch") })
    for phase: Int64 in [1, 2, 4] {
      #expect(dock.forwarded(event(phase, -1), phase: phase) == true)
      #expect(dock.forwarded(event(phase, 0.3, axis: 1), phase: phase) == true)
    }
    var unavailable = DockSwipe(overviewVisible: { false }, toggleWindows: nil)
    #expect(unavailable.forwarded(event(1, -0.1), phase: 1) == true)
  }

  @Test func waitForInitialMotionBeforeStartingMissionControl() {
    var dock = DockSwipe(
      overviewVisible: { false }, toggleWindows: { Issue.record("Unexpected switch") })
    #expect(dock.forwarded(event(1, 0), phase: 1) == false)
    let first = event(2, 0.1)
    #expect(dock.forwarded(first, phase: 2) == true)
    #expect(first.getIntegerValueField(CGEventField(rawValue: 132)!) == 1)
    #expect(dock.forwarded(event(4, 0.8), phase: 4) == true)
  }
}
