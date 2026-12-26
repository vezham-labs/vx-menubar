import AppKit
import Carbon.HIToolbox
import OSLog
import SwiftUI

enum CleaningDuration: Int, CaseIterable, Codable {
  case thirty = 30
  case minute = 60
  case two = 120
  case five = 300
  case manual = 0
  var title: String {
    self == .manual
      ? "Exit manually" : rawValue < 60 ? "\(rawValue) seconds" : "\(rawValue / 60) min"
  }
  var help: String {
    let name = self == .manual ? "Clean Screen" : "Clean Screen for " + title
    return name + " · Hold to exit or press Esc"
  }

  func deadline(from start: ContinuousClock.Instant) -> ContinuousClock.Instant? {
    self == .manual ? nil : start.advanced(by: .seconds(rawValue))
  }
}

@MainActor
final class PulseScreen: ObservableObject {
  enum Exit: String { case escape, hold, timeout, shortcut, focus, layout, media, quit }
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
      guard self?.active == true else { return false }
      if type == .keyDown || type == .keyUp || type == .flagsChanged {
        return Self.blocksFunctionKey(
          Int(event.getIntegerValueField(.keyboardEventKeycode)), modifiers: event.flags)
      }
      guard type.rawValue == NSEvent.EventType.systemDefined.rawValue,
        let system = NSEvent(cgEvent: event), system.subtype.rawValue == 8
      else { return false }
      return Self.blocks(system.data1 >> 16)
    }
    media.interrupted = { [weak self] _ in self?.stop(.media) }
    let keys: CGEventMask =
      1 << CGEventType.keyDown.rawValue | 1 << CGEventType.keyUp.rawValue
      | 1 << CGEventType.flagsChanged.rawValue
    mediaBlocked = AXIsProcessTrusted() && media.install(includeInput: false, additional: keys)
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
    guard let deadline = duration.deadline(from: .now) else { return }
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

  // vx-bot/NOTE: macOS can dispatch Dictation through F5 or a double press of
  // Fn/Globe. Preserve modified shortcuts, including the user's exit gesture.
  nonisolated static func blocksFunctionKey(_ key: Int, modifiers: CGEventFlags) -> Bool {
    guard modifiers.intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift]).isEmpty
    else { return false }
    switch key {
    case kVK_Function, kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7,
      kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15,
      kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20:
      return true
    default: return false
    }
  }

  // vx-bot/NOTE: Suppress volume, mute, brightness, contrast and keyboard backlight.
  // Sleep, power, accessibility and session controls must remain available.
  nonisolated static func blocks(_ key: Int) -> Bool {
    [0, 1, 2, 3, 7, 11, 12, 21, 22, 23].contains(key)
  }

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
    case .rightMouseDown, .otherMouseDown, .scrollWheel, .keyUp: break
    default: super.sendEvent(event)
    }
  }
}

private struct CleaningNotice: View {
  @ObservedObject var cleaner: PulseScreen
  @GestureState private var pressing = false
  private let hold = 1.25
  var body: some View {
    VStack(spacing: 10) {
      Image(systemName: "sparkles").font(.title)
      Text(cleaner.remaining > 0 ? "Clean Screen · \(cleaner.remaining)s" : "Clean Screen")
        .monospacedDigit().font(.headline)
      Label("Hold to Exit", systemImage: "hand.tap")
        .font(.callout.weight(.medium))
        .padding(.horizontal, 16).frame(height: 36)
        .background(alignment: .leading) {
          Rectangle().fill(.white.opacity(0.15))
            .scaleEffect(x: pressing ? 1 : 0, anchor: .leading)
            .animation(pressing ? .linear(duration: hold) : nil, value: pressing)
        }
        .clipShape(Capsule())
        .glassEffect(.regular, in: Capsule())
        .contentShape(Capsule())
        .gesture(
          LongPressGesture(minimumDuration: hold, maximumDistance: 24)
            .updating($pressing) { down, state, _ in state = down }
            .onEnded { _ in cleaner.stop(.hold) }
        )
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { cleaner.stop(.hold) }
      Text("Or press Esc to finish immediately").font(.callout)
      if !cleaner.mediaBlocked {
        Text("Some function and media keys remain active.").font(.caption)
      }
    }.foregroundStyle(.white.opacity(0.55)).frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}
