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

  // vx-bot/NOTE: Previewing a desktop and switching Spaces remain interactive.
  // App Exposé may be disabled for a Mac without its own trackpad. In that
  // case let the Dock show the front app's windows once, on a completed swipe.
  mutating func forward(_ event: CGEvent, phase: Int64) -> Bool {
    let motion = event.getIntegerValueField(CGEventField(rawValue: 123)!)
    guard motion == 2, let toggleWindows else { return true }
    let progress = event.getDoubleValueField(CGEventField(rawValue: 124)!)
    if phase == 1 { route = .waiting }
    if phase == 4 || phase == 8 {
      defer { route = .idle }
      if phase == 4,
        (route == .openWindows && progress <= -0.25)
          || (route == .closeWindows && progress >= 0.25)
      {
        openedWindows = route == .openWindows
        toggleWindows()
      }
      return route == .native
    }
    guard phase == 1 || phase == 2 else { return false }
    if route == .waiting {
      guard progress != 0 else { return false }
      // A down swipe exits Mission Control when the overview is already open.
      let visible = overviewVisible()
      if !visible { openedWindows = false }
      if progress < 0 && !visible {
        route = .openWindows
      } else if progress > 0 && openedWindows {
        route = .closeWindows
      } else {
        route = .native
      }
      if phase == 2 && route == .native {
        event.setIntegerValueField(CGEventField(rawValue: 132)!, value: 1)
        event.setIntegerValueField(CGEventField(rawValue: 134)!, value: 1)
      }
    }
    return route == .native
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
