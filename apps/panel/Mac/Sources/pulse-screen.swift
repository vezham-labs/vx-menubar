import AppKit
import OSLog
import SwiftUI

enum CleaningDuration: Int, CaseIterable, Codable {
  case thirty = 30
  case minute = 60
  case two = 120
  case five = 300
  var title: String { rawValue < 60 ? "\(rawValue) seconds" : "\(rawValue / 60) min" }
}

@MainActor
final class PulseScreen: ObservableObject {
  enum Exit: String { case escape, timeout, shortcut, focus, layout, media, quit }
  private let log = Logger(subsystem: "app.vezham.panel", category: "CleanScreen")
  private var windows = [CleaningWindow]()
  private var countdown: Task<Void, Never>?
  private var subscriptions = [NSObjectProtocol]()
  private let media = EventTap()
  private var lastApplication: NSRunningApplication?
  @Published private(set) var remaining = 0
  @Published private(set) var mediaBlocked = false
  var onActivity: (Bool) -> Void = { _ in }
  var active: Bool { !windows.isEmpty }

  func start(for duration: CleaningDuration) {
    guard !active, let main = NSScreen.main else { return }
    onActivity(true)
    lastApplication = NSWorkspace.shared.frontmostApplication
    remaining = duration.rawValue
    media.filter = { [weak self] type, event in
      guard self?.active == true, type.rawValue == NSEvent.EventType.systemDefined.rawValue,
        let system = NSEvent(cgEvent: event), system.subtype.rawValue == 8
      else { return false }
      return Self.blocks(system.data1 >> 16)
    }
    media.interrupted = { [weak self] in self?.stop(.media) }
    mediaBlocked = AXIsProcessTrusted() && media.install(includeInput: false)
    for screen in NSScreen.screens {
      let window = CleaningWindow(
        contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.level = .screenSaver
      window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
      window.backgroundColor = .black
      window.exit = { [weak self] in self?.stop(.escape) }
      window.contentView = NSHostingView(rootView: CleaningNotice(cleaner: self))
      window.setFrame(screen.frame, display: true)
      windows.append(window)
      window.orderFrontRegardless()
    }
    NSApp.activate()
    (windows.first { $0.screen == main } ?? windows.first)?.makeKeyAndOrderFront(nil)
    let layout = Self.layout()
    for event in [
      NSApplication.didResignActiveNotification,
      NSApplication.didChangeScreenParametersNotification,
    ] {
      subscriptions.append(
        NotificationCenter.default.addObserver(
          forName: event, object: nil, queue: .main
        ) { [weak self] _ in
          MainActor.assumeIsolated {
            if event == NSApplication.didResignActiveNotification {
              self?.stop(.focus, restore: false)
            } else if Self.layoutChanged(from: layout, to: Self.layout()) {
              self?.stop(.layout, restore: false)
            }
          }
        })
    }
    let deadline = ContinuousClock.now.advanced(by: .seconds(duration.rawValue))
    countdown = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled, let self else { return }
        let seconds = Self.secondsLeft(until: deadline, now: .now)
        if seconds == 0 {
          self.stop(.timeout)
          return
        }
        if seconds != self.remaining { self.remaining = seconds }
      }
    }
  }

  // vx-bot/NOTE: Suppress only volume, mute, brightness and keyboard backlight.
  // Sleep, power, accessibility and session controls must remain available.
  nonisolated static func blocks(_ key: Int) -> Bool { [0, 1, 2, 3, 7, 21, 22, 23].contains(key) }

  // vx-bot/NOTE: AppKit can notify without changing the display layout.
  // Fail closed if the system cannot identify a covered display.
  private static func layout() -> [CGDirectDisplayID: CGRect] {
    var frames = [CGDirectDisplayID: CGRect]()
    for screen in NSScreen.screens {
      guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
      else { return [:] }
      frames[id.uint32Value] = screen.frame
    }
    return frames
  }

  static func layoutChanged(
    from original: [CGDirectDisplayID: CGRect], to current: [CGDirectDisplayID: CGRect]
  ) -> Bool {
    original.isEmpty || original != current
  }

  static func secondsLeft(until deadline: ContinuousClock.Instant, now: ContinuousClock.Instant)
    -> Int
  {
    max(0, Int(ceil(now.duration(to: deadline) / .seconds(1))))
  }

  func stop(_ reason: Exit = .shortcut, restore: Bool = true) {
    guard active else { return }
    log.notice("Clean Screen ended with \(reason.rawValue, privacy: .public)")
    countdown?.cancel()
    countdown = nil
    media.remove()
    mediaBlocked = false
    for subscription in subscriptions { NotificationCenter.default.removeObserver(subscription) }
    subscriptions = []
    for window in windows {
      window.contentView = nil
      window.close()
    }
    windows = []
    remaining = 0
    onActivity(false)
    if restore && NSApp.isActive { lastApplication?.activate() }
    lastApplication = nil
  }
}

private final class CleaningWindow: NSPanel {
  var exit: () -> Void = {}
  override var canBecomeKey: Bool { true }
  override func sendEvent(_ event: NSEvent) {
    switch event.type {
    case .keyDown: if event.keyCode == 53 { exit() }
    case .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .keyUp: break
    default: super.sendEvent(event)
    }
  }
}

private struct CleaningNotice: View {
  @ObservedObject var cleaner: PulseScreen
  var body: some View {
    VStack(spacing: 10) {
      Image(systemName: "sparkles").font(.title)
      Text("Clean Screen · \(cleaner.remaining)s").monospacedDigit().font(.headline)
      Text("Press Esc to finish").font(.callout)
      if !cleaner.mediaBlocked { Text("Brightness and volume keys remain active.").font(.caption) }
    }.foregroundStyle(.white.opacity(0.55)).frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}
