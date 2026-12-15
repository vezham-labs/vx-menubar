import AppKit

// vx-bot/NOTE: A window is visible on every display in its mirror set.
// Compositing one shade per physical monitor would compound the dimming.
struct ShadeLevels {
  typealias ID = CGDirectDisplayID
  private var requests: [ID: (group: ID, opacity: Double)] = [:]

  mutating func update(owner: ID, group: ID, opacity: Double) -> ID? {
    guard opacity.isFinite, opacity > 0 else { return remove(owner: owner) }
    return requests.updateValue((group, min(1, opacity)), forKey: owner)?.group
  }

  mutating func remove(owner: ID) -> ID? {
    requests.removeValue(forKey: owner)?.group
  }

  func opacity(for group: ID) -> Double {
    requests.values.lazy.filter { $0.group == group }.map(\.opacity).max() ?? 0
  }
}

@MainActor
final class ShadeCoordinator {
  static let shared = ShadeCoordinator()

  private var levels = ShadeLevels()
  private var windows: [CGDirectDisplayID: NSWindow] = [:]

  private init() {}

  func update(owner: CGDirectDisplayID, group: CGDirectDisplayID, host: NSScreen, opacity: Double) {
    if let old = levels.update(owner: owner, group: group, opacity: opacity), old != group {
      render(old)
    }
    render(group, frame: host.frame)
  }

  func remove(owner: CGDirectDisplayID) {
    if let group = levels.remove(owner: owner) { render(group) }
  }

  private func render(_ group: CGDirectDisplayID, frame: CGRect? = nil) {
    let opacity = levels.opacity(for: group)
    guard opacity > 0 else {
      windows.removeValue(forKey: group)?.close()
      return
    }
    if let window = windows[group] {
      if let frame, window.frame != frame { window.setFrame(frame, display: true) }
      window.alphaValue = opacity
      return
    }
    guard let frame else { return }
    let window = NSWindow(
      contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.backgroundColor = .black
    window.ignoresMouseEvents = true
    window.isOpaque = false
    window.hasShadow = false
    window.animationBehavior = .none
    window.isReleasedWhenClosed = false
    window.hidesOnDeactivate = false
    window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)
    window.collectionBehavior = [
      .canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle,
    ]
    window.alphaValue = opacity
    windows[group] = window
    window.orderFrontRegardless()
  }
}
