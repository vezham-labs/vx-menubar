import SwiftUI
import Testing

@testable import Panel

@Test func thumbFollowsPointerAndDrag() {
  var state = SliderInteraction()
  #expect(state.thumb(accessibilityFocused: false) == .hidden)
  #expect(state.thumb(accessibilityFocused: false, moduleHovered: true) == .visible)
  #expect(state.thumb(accessibilityFocused: false, moduleHovered: false) == .hidden)
  state.hovering = true
  #expect(state.thumb(accessibilityFocused: false) == .visible)
  state.editingChanged(true, keyboard: false)
  state.hovering = false
  #expect(state.thumb(accessibilityFocused: false) == .visible)
  state.editingChanged(false, keyboard: false)
  #expect(state.thumb(accessibilityFocused: false) == .hidden)
}

@Test func thumbTracksInputMethod() {
  var state = SliderInteraction()
  #expect(state.thumb(accessibilityFocused: true) == .visible)
  state.keyboardFocused = true
  #expect(state.thumb(accessibilityFocused: false) == .visible)
  state.editingChanged(true, keyboard: true)
  state.editingChanged(false, keyboard: true)
  #expect(state.thumb(accessibilityFocused: false) == .visible)
  state.hovering = true
  state.editingChanged(true, keyboard: false)
  state.editingChanged(false, keyboard: false)
  #expect(state.thumb(accessibilityFocused: false) == .visible)
  state.hovering = false
  #expect(state.thumb(accessibilityFocused: false) == .hidden)
}

@MainActor private final class SliderTestPanel: NSPanel {
  override var canBecomeKey: Bool { true }
}

extension PanelWindowTests {
  @Test func nativeSliderTracksDragOutsideBounds() async throws {
    _ = NSApplication.shared
    var values: [Double] = []
    let host = NSHostingView(
      rootView: LevelSlider(name: "Test", amount: 0.5) { values.append($0) }
        .environment(\.layoutDirection, .leftToRight))
    let window = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: 240, height: 32),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderBack(nil)
    defer { window.close() }
    window.displayIfNeeded()
    try await Task.sleep(for: .milliseconds(150))

    func send(_ type: NSEvent.EventType, x: CGFloat, y: CGFloat) throws {
      let location = host.convert(NSPoint(x: x, y: y), to: nil)
      let event = try #require(
        NSEvent.mouseEvent(
          with: type, location: location, modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime,
          windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1,
          pressure: type == .leftMouseUp ? 0 : 1))
      window.sendEvent(event)
    }

    let bounds = host.bounds
    try send(.leftMouseDown, x: bounds.midX, y: bounds.midY)
    try send(.leftMouseDragged, x: bounds.width * 0.75, y: bounds.midY)
    let middle = try #require(values.last)
    #expect((0.7...0.85).contains(middle))
    try send(.leftMouseDragged, x: bounds.maxX + 30, y: bounds.maxY + 8)
    try send(.leftMouseUp, x: bounds.maxX + 30, y: bounds.maxY + 8)
    #expect(values.last == 1)
    #expect(values.allSatisfy { (0...1).contains($0) })
  }

  @Test func nativeSliderKeyboardEditing() async throws {
    _ = NSApplication.shared
    var values = [Double]()
    let host = NSHostingView(
      rootView: LevelSlider(name: "Test", amount: 0.5) { values.append($0) }
        .environment(\.layoutDirection, .leftToRight))
    let window = SliderTestPanel(
      contentRect: NSRect(x: 0, y: 0, width: 240, height: 32),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(nil)
    defer { window.close() }
    window.displayIfNeeded()
    try await Task.sleep(for: .milliseconds(200))

    func key(_ code: UInt16, _ scalar: Int, flags: NSEvent.ModifierFlags = []) throws {
      let text = String(try #require(Unicode.Scalar(scalar)))
      let event = try #require(
        NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: flags,
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false,
          keyCode: code))
      window.sendEvent(event)
    }

    try key(48, 9)
    try await Task.sleep(for: .milliseconds(80))
    let arrows: NSEvent.ModifierFlags = [.function, .numericPad]
    try key(124, NSRightArrowFunctionKey, flags: arrows)
    try key(123, NSLeftArrowFunctionKey, flags: arrows)
    try key(126, NSUpArrowFunctionKey, flags: arrows.union([.option, .shift]))
    try key(125, NSDownArrowFunctionKey, flags: arrows.union([.option, .shift]))
    #expect(values == [0.5625, 0.4375, 0.515625, 0.484375])
  }
}
