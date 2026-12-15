import AppKit
import LinkKit

@MainActor
final class EventTap {
  var filter: (CGEventType, CGEvent) -> Bool = { _, _ in false }
  var interrupted: () -> Void = {}
  private var port: CFMachPort?
  private var source: CFRunLoopSource?

  func install(includeInput: Bool) -> Bool {
    remove()
    var mask: UInt64 = 1 << 14
    if includeInput {
      let types: [CGEventType] = [
        .mouseMoved, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
        .leftMouseDragged, .rightMouseDragged, .scrollWheel, .keyDown, .keyUp, .flagsChanged,
      ]
      for type in types { mask |= 1 << type.rawValue }
    }
    guard
      let tap = CGEvent.tapCreate(
        tap: .cgSessionEventTap, place: .headInsertEventTap,
        options: .defaultTap, eventsOfInterest: mask,
        callback: { _, type, event, context in
          guard let context else { return Unmanaged.passUnretained(event) }
          let consumed = MainActor.assumeIsolated {
            let tap = Unmanaged<EventTap>.fromOpaque(context).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
              tap.interrupted()
              return false
            }
            return tap.filter(type, event)
          }
          return consumed ? nil : Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque())
    else { return false }
    let runSource = CFMachPortCreateRunLoopSource(nil, tap, 0)
    CFRunLoopAddSource(CFRunLoopGetMain(), runSource, .commonModes)
    self.source = runSource
    port = tap
    CGEvent.tapEnable(tap: tap, enable: true)
    return true
  }

  func remove() {
    if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
    if let port { CFMachPortInvalidate(port) }
    source = nil
    port = nil
  }
}

@MainActor
final class RemotePointer {
  private(set) var active = false
  private var point = CGPoint.zero
  private var buttons = Set<Bool>()
  private var keys = Set<UInt16>()
  private var flags = CGEventFlags()
  private let source = CGEventSource(stateID: .privateState)
  private var bounds: CGRect { CGDisplayBounds(CGMainDisplayID()) }
  private let allowed: CGEventFlags = [
    .maskShift, .maskControl, .maskAlternate, .maskCommand, .maskSecondaryFn, .maskNumericPad,
  ]

  func enter(at fraction: Double) {
    release()
    active = true
    point = CGPoint(
      x: bounds.minX + 8, y: bounds.minY + (bounds.height - 1) * min(1, max(0, fraction)))
    mouse(.mouseMoved)
  }

  private func mouse(_ kind: CGEventType, right: Bool = false, count: Int = 0) {
    let event = CGEvent(
      mouseEventSource: source, mouseType: kind, mouseCursorPosition: point,
      mouseButton: right ? .right : .left)
    event?.flags = flags
    event?.setIntegerValueField(.mouseEventClickState, value: Int64(count))
    event?.post(tap: .cghidEventTap)
  }

  func move(_ x: Int, _ y: Int) -> Double? {
    let area = bounds
    point.x += CGFloat(max(-4096, min(4096, x)))
    point.y = min(area.maxY - 1, max(area.minY, point.y + CGFloat(max(-4096, min(4096, y)))))
    if point.x < area.minX && buttons.isEmpty {
      release()
      return (point.y - area.minY) / max(1, area.height)
    }
    point.x = min(area.maxX - 1, max(area.minX, point.x))
    mouse(
      buttons.contains(false)
        ? .leftMouseDragged : buttons.contains(true) ? .rightMouseDragged : .mouseMoved,
      right: buttons.contains(true))
    return nil
  }

  func button(_ right: Bool, down: Bool, count: Int) {
    if down { buttons.insert(right) } else { buttons.remove(right) }
    mouse(
      right ? (down ? .rightMouseDown : .rightMouseUp) : (down ? .leftMouseDown : .leftMouseUp),
      right: right, count: min(3, max(1, count)))
  }

  func scroll(_ x: Int, _ y: Int) {
    let event = CGEvent(
      scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: Int32(clamping: y),
      wheel2: Int32(clamping: x), wheel3: 0)
    event?.location = point
    event?.flags = flags
    event?.post(tap: .cghidEventTap)
  }

  func key(_ code: UInt16, down: Bool, mask: UInt64, repeating: Bool) {
    guard code < 128 else { return }
    if down { keys.insert(code) } else { keys.remove(code) }
    flags = CGEventFlags(rawValue: mask).intersection(allowed)
    let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
    event?.flags = flags
    if repeating { event?.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
    event?.post(tap: .cghidEventTap)
  }

  func release() {
    for keyCode in keys { key(keyCode, down: false, mask: 0, repeating: false) }
    flags = []
    for right in buttons { button(right, down: false, count: 1) }
    active = false
  }
}
