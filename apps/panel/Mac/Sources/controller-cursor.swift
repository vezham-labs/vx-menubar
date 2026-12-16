import AppKit

@MainActor
final class ControllerCursor {
  private var anchor: CGPoint?
  private(set) var detached = false
  private var hidden = false
  var captured: Bool { anchor != nil }
  var foreground: () -> Bool = { NSApp.isActive }
  var associate: (Bool) -> CGError = { CGAssociateMouseAndMouseCursorPosition($0 ? 1 : 0) }
  var hide: () -> CGError = { CGDisplayHideCursor(CGMainDisplayID()) }
  var show: () -> CGError = { CGDisplayShowCursor(CGMainDisplayID()) }
  var warp: (CGPoint) -> CGError = { CGWarpMouseCursorPosition($0) }

  // vx-bot/NOTE: Only the foreground app can detach the hardware pointer.
  // A menu bar app can park it without taking focus from the user's app.
  func capture(at point: CGPoint) -> Bool {
    guard !captured, !detached, !hidden else { return false }
    detached = foreground() && associate(false) == .success
    hidden = hide() == .success
    anchor = point
    guard hold() else {
      release()
      return false
    }
    return true
  }

  func hold() -> Bool {
    guard let anchor else { return false }
    return detached || warp(anchor) == .success
  }

  // vx-bot/NOTE: Cursor visibility is reference counted. After partial failure,
  // repeat only the unfinished operation, never a successful show.
  @discardableResult
  func release(at position: CGPoint? = nil) -> Bool {
    var positioned = true
    if captured, let position { positioned = warp(position) == .success }
    anchor = nil
    if detached && associate(true) == .success { detached = false }
    if hidden && show() == .success { hidden = false }
    return positioned && !detached && !hidden
  }

  isolated deinit { release() }
}
