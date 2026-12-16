import AppKit

@MainActor
struct DockSwipe {
  private enum Route {
    case idle, waiting, native, openWindows, closeWindows
  }

  private var route = Route.idle
  private var openedWindows = false
  private let overviewVisible: () -> Bool
  private let toggleWindows: (() -> Void)?

  init(overviewVisible: @escaping () -> Bool, toggleWindows: (() -> Void)?) {
    self.overviewVisible = overviewVisible
    self.toggleWindows = toggleWindows
  }

  init() {
    self.init(overviewVisible: Self.dockOverviewVisible, toggleWindows: Self.windowAction)
  }

  // vx-bot/NOTE: Let the Dock track progress in both directions. A Mac without
  // the App Exposé gesture enabled can ignore a downward stream entirely.
  mutating func forward(_ event: CGEvent, phase: Int64, post: (CGEvent) -> Void) {
    guard event.getIntegerValueField(CGEventField(rawValue: 123)!) == 2 else {
      post(event)
      return
    }
    let progress = event.getDoubleValueField(CGEventField(rawValue: 124)!)
    if phase == 1 { route = .waiting }
    if phase == 4 || phase == 8 {
      defer { route = .idle }
      switch route {
      case .openWindows:
        if phase == 4, progress <= -0.25, let toggleWindows, !overviewVisible() {
          // Cancel before invoking the release action so a late native end
          // cannot reopen the overview. Never toggle an interactive overview.
          setPhase(event, 8)
          post(event)
          openedWindows = true
          toggleWindows()
        } else {
          post(event)
        }
      case .closeWindows:
        if phase == 4, progress >= 0.25, overviewVisible() {
          openedWindows = false
          toggleWindows?()
        }
      case .native: post(event)
      case .idle, .waiting: break
      }
      return
    }
    guard phase == 1 || phase == 2 else { return }
    if route == .waiting {
      guard progress != 0 else { return }
      // Ordinary Mission Control swipes require no WindowServer query.
      let visible = (progress < 0 || openedWindows) && overviewVisible()
      if !visible { openedWindows = false }
      if progress < 0 && !visible {
        route = .openWindows
      } else if progress > 0 && openedWindows {
        route = .closeWindows
      } else {
        route = .native
      }
      if phase == 2 { setPhase(event, 1) }
    }
    if route == .native || route == .openWindows { post(event) }
  }

  private func setPhase(_ event: CGEvent, _ phase: Int64) {
    for field: UInt32 in [132, 134] {
      event.setIntegerValueField(CGEventField(rawValue: field)!, value: phase)
    }
  }

  private static func dockOverviewVisible() -> Bool {
    guard
      let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock")
        .first,
      let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID)
        as? [[String: Any]]
    else { return true }
    return windows.contains {
      $0[kCGWindowOwnerPID as String] as? Int32 == dock.processIdentifier
        && $0[kCGWindowLayer as String] as? Int == 18
    }
  }

  // vx-bot/REF: Hammerspoon hs.spaces.toggleAppExpose. This optional private
  // Dock notification invokes App Exposé without changing gesture preferences.
  private static let windowAction: (() -> Void)? = {
    let path =
      "/System/Library/Frameworks/ApplicationServices.framework/Frameworks/HIServices.framework/HIServices"
    guard let handle = dlopen(path, RTLD_LAZY),
      let symbol = dlsym(handle, "CoreDockSendNotification")
    else { return nil }
    typealias Notify = @convention(c) (CFString, Int32) -> Int32
    let notify = unsafeBitCast(symbol, to: Notify.self)
    return { _ = notify("com.apple.expose.front.awake" as CFString, 0) }
  }()
}
