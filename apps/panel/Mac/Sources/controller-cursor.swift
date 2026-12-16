import AppKit

@MainActor
final class ControllerCursor {
  private var previous: NSRunningApplication?
  private var detached = false
  private var hidden = false
  var captured: Bool { detached && hidden }
  var foreground: () -> Bool = { NSApp.isActive }
  var associate: (Bool) -> CGError = { CGAssociateMouseAndMouseCursorPosition($0 ? 1 : 0) }
  var hide: () -> CGError = { CGDisplayHideCursor(CGMainDisplayID()) }
  var show: () -> CGError = { CGDisplayShowCursor(CGMainDisplayID()) }
  var warp: (CGPoint) -> CGError = { CGWarpMouseCursorPosition($0) }

  func requestFocus() {
    guard !foreground() else { return }
    previous = NSWorkspace.shared.frontmostApplication
    NSApp.activate()
  }

  func relinquishFocus() {
    previous = nil
  }

  // vx-bot/NOTE: A session event tap alone doesn't keep the hardware cursor still.
  // Quartz preserves relative movement while the foreground app owns the cursor.
  func capture() -> Bool {
    guard !detached, !hidden, foreground(), associate(false) == .success else { return false }
    detached = true
    guard hide() == .success else {
      release()
      return false
    }
    hidden = true
    return true
  }

  // vx-bot/NOTE: Cursor visibility is reference counted. After partial failure,
  // repeat only the unfinished operation, never a successful show.
  @discardableResult
  func release(at position: CGPoint? = nil) -> Bool {
    var positioned = true
    if detached {
      if let position { positioned = warp(position) == .success }
      if associate(true) == .success { detached = false }
    }
    if hidden && show() == .success { hidden = false }
    guard !detached && !hidden else { return false }
    let app = previous
    previous = nil
    if let app, !app.isTerminated, foreground(), app != .current {
      NSApp.yieldActivation(to: app)
      app.activate(options: [])
    }
    return positioned
  }

  isolated deinit { release() }
}
