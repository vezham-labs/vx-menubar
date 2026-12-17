import AppKit

// vx-bot/NOTE: Preview can absorb motion near Actual Size. Only correct an
// exact round trip. A different zoom target is always up to the user.
struct PreviewRoundTrip {
  private var origin = CGPoint.zero
  private var scale = 1.0
  private var firstEnd: ContinuousClock.Instant?
  private var reversing = false

  mutating func begin(at point: CGPoint, now: ContinuousClock.Instant = .now) -> Bool {
    if let firstEnd, now - firstEnd < .seconds(2), origin == point {
      self.firstEnd = nil
      reversing = true
      return true
    }
    self = Self()
    origin = point
    return false
  }

  mutating func change(_ delta: Double) {
    scale *= 1 + delta
  }

  mutating func end(now: ContinuousClock.Instant = .now) -> Bool {
    if reversing {
      defer { self = Self() }
      return abs(scale - 1) <= 0.000001
    }
    if abs(scale - 1) >= 0.01 { firstEnd = now }
    return false
  }

  static func adjustment(from start: CGSize, to current: CGSize) -> Double? {
    guard start.width > 0, start.height > 0, current.width > 0, current.height > 0 else {
      return nil
    }
    let ratio = start.width / current.width
    guard abs(start.width - current.width) > 0.5, abs(ratio - 1) <= 0.20,
      abs(ratio - start.height / current.height) < 0.001
    else { return nil }
    return ratio - 1
  }
}

// vx-bot/NOTE: Read only the first page's geometry in the focused PDF.
// Keep Accessibility IPC off the event tap and never fetch document text.
actor PreviewPage {
  let pid: pid_t
  private var initial: (AXUIElement, CGSize, ContinuousClock.Instant)?

  init(pid: pid_t) { self.pid = pid }

  @MainActor static var active: pid_t? {
    guard let app = NSWorkspace.shared.frontmostApplication,
      app.bundleIdentifier == "com.apple.Preview"
    else { return nil }
    return app.processIdentifier
  }

  func capture() {
    guard let (page, size) = measure() else { return }
    initial = (page, size, .now)
  }

  func adjustment(before firstUpdate: ContinuousClock.Instant) -> Double? {
    guard let (page, original, captured) = initial, captured < firstUpdate,
      !Task.isCancelled, let (current, size) = measure(),
      CFEqual(page, current)
    else { return nil }
    return PreviewRoundTrip.adjustment(from: original, to: size)
  }

  private func measure() -> (AXUIElement, CGSize)? {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.085)
    guard let focus = value(app, kAXFocusedUIElementAttribute),
      CFGetTypeID(focus) == AXUIElementGetTypeID()
    else { return nil }
    let document = focus as! AXUIElement
    AXUIElementSetMessagingTimeout(document, 0.085)
    guard value(document, kAXSubroleAttribute) as? String == "AXSharedDocumentContainer" else {
      return nil
    }
    var pages: CFArray?
    guard
      AXUIElementCopyAttributeValues(document, kAXChildrenAttribute as CFString, 0, 1, &pages)
        == .success,
      let page = (pages as? [AXUIElement])?.first
    else { return nil }
    AXUIElementSetMessagingTimeout(page, 0.085)
    guard value(page, kAXRoleAttribute) as? String == "AXPage",
      let raw = value(page, kAXSizeAttribute), CFGetTypeID(raw) == AXValueGetTypeID()
    else { return nil }
    var size = CGSize.zero
    guard AXValueGetValue(raw as! AXValue, .cgSize, &size) else { return nil }
    return (page, size)
  }

  private func value(_ item: AXUIElement, _ attribute: String) -> CFTypeRef? {
    var result: CFTypeRef?
    guard AXUIElementCopyAttributeValue(item, attribute as CFString, &result) == .success else {
      return nil
    }
    return result
  }
}
