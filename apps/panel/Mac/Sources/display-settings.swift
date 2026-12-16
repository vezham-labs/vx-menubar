import AppKit
import ApplicationServices
import OSLog

import func Carbon.IsSecureEventInputEnabled

// vx-bot/NOTE: Accessibility calls to Settings can block. Keep them off Link's
// main actor, where a stalled heartbeat would disconnect the paired Mac.
actor UniversalControlSettings {
  private let log = Logger(subsystem: "app.vezham.panel", category: "UniversalControl")
  private var settings: AXUIElement?
  private var deadline = ContinuousClock.now + .seconds(12)

  @MainActor private static func open() async -> pid_t? {
    guard !Task.isCancelled, !IsSecureEventInputEnabled(),
      let url = URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension")
    else { return nil }
    let options = NSWorkspace.OpenConfiguration()
    options.activates = true
    options.addsToRecentItems = false
    guard let app = try? await NSWorkspace.shared.open(url, configuration: options),
      app.bundleIdentifier == "com.apple.systempreferences"
    else { return nil }
    return app.processIdentifier
  }

  private var allowed: Bool {
    ContinuousClock.now < deadline && !Task.isCancelled && !IsSecureEventInputEnabled()
      && AXIsProcessTrusted()
  }

  @MainActor private static var existingSettings: (pid_t, Bool)? {
    guard
      let app = NSRunningApplication.runningApplications(
        withBundleIdentifier: "com.apple.systempreferences"
      ).first
    else { return nil }
    return (app.processIdentifier, app.isActive)
  }

  @MainActor private static func activate(_ pid: pid_t) {
    guard !Task.isCancelled, let app = NSRunningApplication(processIdentifier: pid),
      app.bundleIdentifier == "com.apple.systempreferences"
    else { return }
    app.activate()
  }

  private func load() async -> Bool {
    guard let pid = await Self.open(), allowed else {
      log.notice("Could not open Display Settings")
      return false
    }
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.4)
    settings = app
    for _ in 0..<22 {
      guard allowed else { return false }
      if pane() != nil { return true }
      try? await Task.sleep(for: .milliseconds(160))
    }
    return false
  }

  func arrange() async {
    guard await load(), let view = pane(), allowed else { return }
    let buttons = view.children.filter {
      $0.role == "AXButton" && $0.labels.contains("Arrange…")
    }
    if buttons.count == 1 { buttons[0].press() }
  }

  func check(_ name: String) async -> UniversalStatus {
    guard AXIsProcessTrusted() else { return .needsAccess }
    guard UniversalMatch.usable(name) else { return .ambiguous }
    guard allowed else { return .busy }
    if let (pid, active) = await Self.existingSettings {
      settings = AXUIElementCreateApplication(pid)
      if active && pane() == nil { return .busy }
      if !active && pane() != nil {
        await Self.activate(pid)
      }
    }
    if pane() == nil {
      guard await load() else { return .unverified }
    }

    switch await keyboardMenu(name, inspectOnly: false) {
    case .stop(let status):
      log.notice("Keyboard and mouse menu check ended with \(status.title, privacy: .public)")
      return status
    case .linked: break
    case .connect:
      // Let Displays finish updating before reopening the menu read-only.
      for _ in 0..<22 {
        try? await Task.sleep(for: .milliseconds(200))
        guard allowed, let view = pane() else { return .busy }
        if hasTile(view, name: name) { break }
      }
      guard case .linked = await keyboardMenu(name, inspectOnly: true) else { return .unverified }
    }
    log.notice("Confirmed native link in the keyboard and mouse menu")
    return .linked
  }

  private func pane() -> AXUIElement? {
    guard let windows = settings?.elements(kAXWindowsAttribute) else { return nil }
    for window in windows
    where window.labels.contains("Displays") || window.text(kAXIdentifierAttribute) == "Main" {
      if !window.elements("AXSheets").isEmpty { return nil }
      if let content = window.findContainer(depth: 6) { return content }
    }
    return nil
  }

  private func displayButtons(_ view: AXUIElement) -> [AXUIElement] {
    view.children.filter { $0.role == "AXScrollArea" && $0.labels.contains("Displays") }
      .flatMap(\.children).filter { $0.role == "AXButton" }
  }

  private func hasTile(_ view: AXUIElement, name: String) -> Bool {
    displayButtons(view).contains { tile in
      tile.labels.contains { UniversalMatch.tile($0, matches: name) }
    }
  }

  // vx-bot/NOTE: Pressing a checked menu item disconnects that Mac. A display
  // tile alone could also be mirroring, so only a keyboard-menu mark confirms a link.
  private func keyboardMenu(_ name: String, inspectOnly: Bool) async -> UniversalMatch.Decision {
    guard allowed, let view = pane(), let add = view.addButton, add.enabled else {
      return .stop(.unavailable)
    }
    guard add.menu == nil else { return .stop(.busy) }
    guard allowed, add.press() else { return .stop(.unverified) }
    var opened: AXUIElement?
    defer {
      if let opened { AXUIElementPerformAction(opened, kAXCancelAction as CFString) }
    }
    var candidate: UniversalMatch.Decision?
    for attempt in 0..<16 {
      try? await Task.sleep(for: .milliseconds(175))
      guard allowed, let current = pane() else { return .stop(.busy) }
      guard let menu = add.menu else {
        if opened != nil { return .stop(.busy) }
        continue
      }
      if let opened, !CFEqual(opened, menu) { return .stop(.busy) }
      opened = menu
      let items = menu.children
      let decision = UniversalMatch.decide(items.map(\.entry), name: name)
      switch decision {
      case .stop(.unavailable) where attempt < 15:
        candidate = nil
        continue
      case .connect(let index):
        if inspectOnly || hasTile(current, name: name) {
          if attempt < 5 { continue }
          return .stop(.unverified)
        }
        guard candidate == decision else {
          candidate = decision
          continue
        }
        let item = items[index]
        guard allowed, let currentMenu = add.menu, CFEqual(menu, currentMenu),
          UniversalMatch.decide(currentMenu.children.map(\.entry), name: name) == decision,
          item.entry == .device(name, marked: false, enabled: true),
          let pane = pane(), !displayButtons(pane).isEmpty, !hasTile(pane, name: name),
          allowed, item.press()
        else { return .stop(.unverified) }
        log.notice("Requested native keyboard and mouse link")
        return decision
      default: return decision
      }
    }
    return .stop(.unverified)
  }
}

extension AXUIElement {
  fileprivate func read(_ key: String) -> CFTypeRef? {
    AXUIElementSetMessagingTimeout(self, 0.4)
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(self, key as CFString, &value) == .success else {
      return nil
    }
    return value
  }

  fileprivate func text(_ key: String) -> String { read(key) as? String ?? "" }

  fileprivate func elements(_ key: String) -> [AXUIElement] {
    read(key) as? [AXUIElement] ?? []
  }

  fileprivate var children: [AXUIElement] { elements(kAXChildrenAttribute) }
  fileprivate var role: String { text(kAXRoleAttribute) }
  fileprivate var labels: [String] {
    [text(kAXTitleAttribute), text(kAXDescriptionAttribute)].filter { !$0.isEmpty }
  }
  fileprivate var enabled: Bool { (read(kAXEnabledAttribute) as? Bool) == true }
  fileprivate var addButton: AXUIElement? {
    children.first {
      $0.text(kAXIdentifierAttribute) == "plus" && $0.labels.contains("Add")
    }
  }
  fileprivate var menu: AXUIElement? { children.first { $0.role == "AXMenu" } }

  fileprivate var menuMark: Bool? {
    var mark: CFTypeRef?
    switch AXUIElementCopyAttributeValue(self, kAXMenuItemMarkCharAttribute as CFString, &mark) {
    case .noValue: return false
    case .success: return (mark as? String).map { !$0.isEmpty }
    default: return nil
    }
  }

  fileprivate var entry: UniversalMatch.Entry {
    guard let label = labels.first else { return .separator }
    if role == "AXMenuItem", text(kAXIdentifierAttribute) == "menuAction:" {
      return .device(label, marked: menuMark, enabled: enabled)
    }
    return .heading(label)
  }

  @discardableResult
  fileprivate func press() -> Bool {
    AXUIElementSetMessagingTimeout(self, 0.6)
    return AXUIElementPerformAction(self, kAXPressAction as CFString) == .success
  }

  fileprivate func findContainer(depth: Int) -> AXUIElement? {
    guard depth > 0 else { return nil }
    if addButton != nil
      || children.contains(where: {
        $0.role == "AXScrollArea" && $0.labels.contains("Displays")
      })
    {
      return self
    }
    for child in children
    where !["AXToolbar", "AXScrollArea", "AXList", "AXButton", "AXStaticText"].contains(child.role)
    {
      if let found = child.findContainer(depth: depth - 1) { return found }
    }
    return nil
  }
}
