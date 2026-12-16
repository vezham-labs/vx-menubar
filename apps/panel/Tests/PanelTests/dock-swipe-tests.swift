import AppKit
import Testing

@testable import Panel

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
    var posted = 0
    let dock = DockSwipe(overviewVisible: { false }, toggleWindows: { toggles += 1 })
    let receiver = NativeGestureReceiver(dock: dock) { _ in posted += 1 }
    for (phase, progress): (Int64, Double) in [(1, 0), (2, -0.3), (2, -1), (4, -1), (4, -1)] {
      let packet = try #require(source.capture(event(phase, progress)))
      #expect(receiver.receive(packet, at: .zero))
    }
    receiver.cancel(at: .zero)
    #expect(toggles == 1)
    #expect(posted == 0)
  }

  @Test func interruptionsAndReversalsCannotOpenWindows() throws {
    let source = NativeGestureSource()
    let dock = DockSwipe(
      overviewVisible: { false }, toggleWindows: { Issue.record("Unexpected switch") })
    let receiver = NativeGestureReceiver(dock: dock) { _ in Issue.record("Unexpected native event")
    }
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
      let forwarded = dock.forward(event(phase, value), phase: phase)
      #expect(!forwarded)
    }
    #expect(count == 2)
    let next = dock.forward(event(1, 0.2), phase: 1)
    #expect(next)
  }

  @Test func nativeExitAndSpacesStayInteractive() {
    var dock = DockSwipe(
      overviewVisible: { true }, toggleWindows: { Issue.record("Unexpected switch") })
    for phase: Int64 in [1, 2, 4] {
      #expect(dock.forward(event(phase, -1), phase: phase) == true)
      #expect(dock.forward(event(phase, 0.3, axis: 1), phase: phase) == true)
    }
    var unavailable = DockSwipe(overviewVisible: { false }, toggleWindows: nil)
    #expect(unavailable.forward(event(1, -0.1), phase: 1) == true)
  }

  @Test func waitForInitialMotionBeforeStartingMissionControl() {
    var dock = DockSwipe(
      overviewVisible: { false }, toggleWindows: { Issue.record("Unexpected switch") })
    #expect(dock.forward(event(1, 0), phase: 1) == false)
    let first = event(2, 0.1)
    #expect(dock.forward(first, phase: 2) == true)
    #expect(first.getIntegerValueField(CGEventField(rawValue: 132)!) == 1)
    #expect(dock.forward(event(4, 0.8), phase: 4) == true)
  }
}
