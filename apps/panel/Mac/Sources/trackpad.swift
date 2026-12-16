import AppKit
import Carbon.HIToolbox
import LinkKit

struct Trackpad {
  private var origin: CGPoint?
  private var fingers = 0
  private var span: CGFloat = 0
  private var zoom: CGFloat = 0
  private var committed = false
  private(set) var suppressScroll = false

  mutating func read(_ event: NSEvent) -> TrackpadAction? {
    switch event.type {
    case .gesture:
      let touches = event.allTouches().filter {
        $0.type == .indirect && !$0.isResting && !$0.phase.intersection(.touching).isEmpty
      }
      return update(touches.map(\.normalizedPosition))
    case .magnify:
      // vx-bot/NOTE: A device can report both contacts and a magnify event.
      // Never translate the same pinch twice.
      guard fingers < 2 else { return nil }
      if event.phase.contains(.began) { zoom = 0 }
      if !event.phase.intersection([.ended, .cancelled]).isEmpty {
        zoom = 0
        suppressScroll = false
        return nil
      }
      zoom += event.magnification
      guard abs(zoom) >= 0.14 else { return nil }
      let action: TrackpadAction = zoom > 0 ? .zoomIn : .zoomOut
      zoom = 0
      suppressScroll = true
      return action
    default: return nil
    }
  }

  // vx-bot/NOTE: Touch positions stay on the controller. Only the recognized
  // action crosses Link, once per swipe or once per pinch step.
  mutating func update(_ points: [CGPoint]) -> TrackpadAction? {
    guard (2...4).contains(points.count),
      points.allSatisfy({ (0...1).contains($0.x) && (0...1).contains($0.y) })
    else {
      self = Trackpad()
      return nil
    }
    let count = CGFloat(points.count)
    let center = CGPoint(
      x: points.reduce(0) { $0 + $1.x } / count, y: points.reduce(0) { $0 + $1.y } / count)
    let distance = hypot(points[0].x - points[1].x, points[0].y - points[1].y)
    guard !committed else { return nil }
    guard let origin, fingers == points.count else {
      self.origin = center
      fingers = points.count
      span = distance
      suppressScroll = fingers >= 3
      return nil
    }
    let dx = center.x - origin.x
    let dy = center.y - origin.y
    if fingers == 2 {
      guard span > 0 else { return nil }
      let delta = distance - span
      guard abs(delta) >= 0.075, abs(delta) > hypot(dx, dy) * 1.35 else { return nil }
      span = distance
      self.origin = center
      suppressScroll = true
      return delta > 0 ? .zoomIn : .zoomOut
    }
    if abs(dx) >= 0.11, abs(dx) > abs(dy) * 1.4 {
      committed = true
      return dx < 0 ? .nextDesktop : .previousDesktop
    }
    if abs(dy) >= 0.13, abs(dy) > abs(dx) * 1.4 {
      committed = true
      return dy > 0 ? .missionControl : .appWindows
    }
    return nil
  }
}

extension TrackpadAction {
  var shortcut: (code: CGKeyCode, flags: CGEventFlags) {
    switch self {
    case .previousDesktop: (CGKeyCode(kVK_LeftArrow), .maskControl)
    case .nextDesktop: (CGKeyCode(kVK_RightArrow), .maskControl)
    case .missionControl: (CGKeyCode(kVK_UpArrow), .maskControl)
    case .appWindows: (CGKeyCode(kVK_DownArrow), .maskControl)
    case .zoomIn: (CGKeyCode(kVK_ANSI_Equal), .maskCommand)
    case .zoomOut: (CGKeyCode(kVK_ANSI_Minus), .maskCommand)
    }
  }
}
