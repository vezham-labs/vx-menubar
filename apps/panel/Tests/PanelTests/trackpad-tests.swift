import AppKit
import Carbon.HIToolbox
import LinkKit
import Testing

@testable import Panel

private func contacts(_ count: Int, dx: CGFloat = 0, dy: CGFloat = 0) -> [CGPoint] {
  (0..<count).map { CGPoint(x: 0.28 + CGFloat($0) * 0.12 + dx, y: 0.5 + dy) }
}

@Test(arguments: [3, 4])
func directionalSwipeFiresOnceUntilLift(_ fingers: Int) {
  let expected: [(CGFloat, CGFloat, TrackpadAction)] = [
    (-0.2, 0, .nextDesktop), (0.21, 0, .previousDesktop), (0, 0.18, .missionControl),
    (0, -0.18, .appWindows),
  ]
  var state = Trackpad()
  for (dx, dy, expected) in expected {
    #expect(state.update(contacts(fingers)) == nil)
    #expect(state.suppressScroll)
    #expect(state.update(contacts(fingers, dx: 0.01)) == nil)
    #expect(state.update(contacts(fingers, dx: dx, dy: dy)) == expected)
    #expect(state.update(contacts(fingers, dx: -dx, dy: -dy)) == nil)
    #expect(state.update(contacts(2)) == nil)
    #expect(state.update([]) == nil)
    #expect(!state.suppressScroll)
  }
}

@Test func twoFingerPanAndDiagonalMotionDoNotTriggerShortcuts() {
  var state = Trackpad()
  #expect(state.update(contacts(2)) == nil)
  #expect(state.update(contacts(2, dx: 0.3, dy: -0.17)) == nil)
  #expect(!state.suppressScroll)
  #expect(state.update(contacts(3)) == nil)
  #expect(state.update(contacts(3, dx: 0.2, dy: 0.19)) == nil)
  #expect(state.update(contacts(5)) == nil)
  #expect(state.update([.zero, CGPoint(x: CGFloat.nan, y: 0)]) == nil)
  #expect(!state.suppressScroll)
}

@Test func pinchIsIndependentOfTouchOrderAndCanReverse() {
  var state = Trackpad()
  let a = [CGPoint(x: 0.45, y: 0.6), CGPoint(x: 0.55, y: 0.6)]
  let b = [CGPoint(x: 0.62, y: 0.6), CGPoint(x: 0.38, y: 0.6)]
  #expect(state.update(a) == nil)
  #expect(state.update(b) == .zoomIn)
  #expect(state.suppressScroll)
  #expect(state.update(b) == nil)
  #expect(state.update(a) == .zoomOut)
  #expect(state.update(contacts(1)) == nil)
  #expect(!state.suppressScroll)
}

@Test func trackpadActionsSendOnlyTheRecognizedShortcut() throws {
  let shortcuts: [(TrackpadAction, Int, CGEventFlags)] = [
    (.previousDesktop, kVK_LeftArrow, .maskControl), (.nextDesktop, kVK_RightArrow, .maskControl),
    (.missionControl, kVK_UpArrow, .maskControl), (.appWindows, kVK_DownArrow, .maskControl),
    (.zoomIn, kVK_ANSI_Equal, .maskCommand), (.zoomOut, kVK_ANSI_Minus, .maskCommand),
  ]
  for (action, key, flags) in shortcuts {
    #expect(action.shortcut.code == CGKeyCode(key))
    #expect(action.shortcut.flags == flags)
    let data = try JSONEncoder().encode(Message.gesture(action))
    #expect(try JSONDecoder().decode(Message.self, from: data) == .gesture(action))
  }
}
