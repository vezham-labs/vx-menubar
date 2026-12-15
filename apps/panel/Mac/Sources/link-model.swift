import AppKit
import DisplayKit
import LinkKit
import SwiftUI
import SystemConfiguration

import func Carbon.IsSecureEventInputEnabled

@MainActor
final class LinkModel: ObservableObject {
  enum State { case idle, inviting, connecting, receiving, linked, controlling }
  @Published private(set) var state = State.idle
  @Published var host = ""
  @Published var code = ""
  @Published var edge = Edge.full
  @Published var notice = ""
  @Published private(set) var mediaKeys = false
  private let defaults: UserDefaults
  @Published var remote: [Control: Double] = [:]
  var levels: () -> Message? = { nil }
  var adjust: (Control, Double) -> Void = { _, _ in }
  var canMirror: () -> Bool = { false }
  var mirror: () -> Void = {}
  var media: (Int, Bool, Bool) -> Bool = { _, _, _ in false }
  private let channel = Channel()
  private let tap = EventTap()
  private let target = RemotePointer()
  private var receiving = false
  private var lastReturn = ContinuousClock.now
  private var timer: Task<Void, Never>?
  private var observers: [NSObjectProtocol] = []
  private var sourceBounds = CGRect.zero
  private var localFraction = 0.5
  private var outbound: Bool { state == .linked || state == .controlling }
  private var trusted: Bool { AXIsProcessTrusted() }

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    channel.onReady = { [weak self] in self?.ready() }
    channel.onMessage = { [weak self] in self?.receive($0) }
    channel.onClose = { [weak self] in self?.stop($0) }
    tap.filter = { [weak self] in self?.handle($0, $1) ?? false }
    tap.interrupted = { [weak self] in
      Task { @MainActor in
        self?.mediaKeys = false
        self?.stop("Input paused by macOS. Reconnect to continue.")
      }
    }
    for event in [
      NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
      NSWorkspace.screensDidSleepNotification,
    ] {
      observers.append(
        NSWorkspace.shared.notificationCenter.addObserver(forName: event, object: nil, queue: .main)
        { [weak self] _ in
          Task { @MainActor in self?.stop("Sharing stopped when the session changed.") }
        })
    }
    observers.append(
      DistributedNotificationCenter.default().addObserver(
        forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main
      ) { [weak self] _ in
        Task { @MainActor in self?.stop("Sharing stopped on lock.") }
      })
  }

  var localHost: String {
    if let name = SCDynamicStoreCopyLocalHostName(nil) as String? { return name + ".local" }
    return ProcessInfo.processInfo.hostName
  }

  private func permission() -> Bool {
    guard trusted else {
      notice = "Enable Panel in Privacy & Security → Accessibility, then retry."
      return false
    }
    return true
  }

  func setMedia(_ enabled: Bool) {
    if enabled && !permission() { return }
    mediaKeys = enabled
    notice = ""
    configureTap()
    if mediaKeys == enabled { defaults.set(enabled, forKey: "panel.mediaKeys") }
  }

  func restoreMediaKeys() {
    if defaults.bool(forKey: "panel.mediaKeys") { setMedia(true) }
  }

  private func configureTap() {
    if !mediaKeys && !outbound {
      tap.remove()
      return
    }
    if !tap.install(includeInput: outbound) {
      mediaKeys = false
      stop("Allow Panel in Accessibility and Input Monitoring, then try again.")
    }
  }

  func invite() {
    guard state == .idle, permission() else { return }
    receiving = true
    notice = ""
    state = .inviting
    code = Channel.makeCode()
    do { try channel.listen(code: code) } catch { stop("Cannot accept connections on this Mac.") }
  }

  func connect() {
    guard state == .idle, permission() else { return }
    receiving = false
    notice = ""
    state = .connecting
    do {
      try channel.connect(host: host.trimmingCharacters(in: .whitespacesAndNewlines), code: code)
    } catch { stop("Enter the host and 24-character key shown on the other Mac.") }
  }

  private func ready() {
    code = ""
    state = receiving ? .receiving : .linked
    configureTap()
    guard channel.ready else { return }
    if receiving, let initial = levels() { channel.send(initial) }
    timer = Task { [weak self] in
      var previous: Message?
      var tick = 0
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled, let self else { return }
        tick += 1
        if receiving && tick % 4 == 0, let current = levels(), current != previous {
          channel.send(current)
          previous = current
        }
        if !trusted || IsSecureEventInputEnabled() {
          stop("Control stopped for a protected input or a permission change.")
          return
        }
      }
    }
  }

  func stop(_ reason: String = "") {
    let wasActive = state != .idle
    timer?.cancel()
    timer = nil
    channel.stop()
    target.release()
    remote.removeAll()
    if state == .controlling { restore(localFraction) }
    state = .idle
    code = ""
    if wasActive || !mediaKeys { notice = reason }
    if wasActive { configureTap() } else if !mediaKeys { tap.remove() }
  }

  private func restore(_ fraction: Double) {
    let y = sourceBounds.minY + max(0, min(1, fraction)) * (sourceBounds.height - 1)
    CGWarpMouseCursorPosition(CGPoint(x: sourceBounds.maxX - 28, y: y))
    CGDisplayShowCursor(CGMainDisplayID())
    lastReturn = .now
    state = .linked
  }

  func setRemote(_ key: Control, _ value: Double) {
    guard outbound, (0...1).contains(value) else { return }
    remote[key] = value
    channel.send(.adjust(key.rawValue, value))
  }

  private func receive(_ message: Message) {
    guard !IsSecureEventInputEnabled(), trusted else {
      stop("Protected input. Sharing stopped.")
      return
    }
    if !receiving {
      if case .levels(let brightness, let contrast, let volume) = message {
        remote[.brightness] = min(1, max(0, brightness))
        remote[.contrast] = contrast.map { min(1, max(0, $0)) }
        remote[.volume] = volume.map { min(1, max(0, $0)) }
      }
      if case .leave(let y) = message, state == .controlling { restore(edge.home(y)) }
      return
    }
    guard state == .receiving else { return }
    if case .adjust(let raw, let value) = message, let key = Control(rawValue: raw), key != .mute,
      (0...1).contains(value)
    {
      adjust(key, value)
      return
    }
    if case .enter(let y) = message {
      target.enter(at: y)
      return
    }
    guard target.active else { return }
    switch message {
    case .leave: target.release()
    case .move(let dx, let dy):
      if let y = target.move(dx, dy) { channel.send(.leave(y)) }
    case .button(let right, let down, let count): target.button(right, down: down, count: count)
    case .scroll(let dx, let dy): target.scroll(dx, dy)
    case .key(let code, let down, let flags, let repeated):
      target.key(code, down: down, mask: flags, repeating: repeated)
    case .media(let code): _ = media(code, true, true)
    default: break
    }
  }

  private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
    let active = state == .controlling
    if type.rawValue == 14 {
      guard let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == 8 else { return false }
      let key = (ns.data1 >> 16) & 65535
      let pressed = (ns.data1 >> 8) & 255 == 10
      guard [0, 1, 2, 3, 7].contains(key) else { return false }
      if active {
        if pressed { channel.send(.media(key)) }
        return true
      }
      if mediaKeys, key == 3,
        ns.modifierFlags.intersection([.command, .option, .control, .shift]) == .command
      {
        guard canMirror() else { return false }
        if pressed && ns.data1 & 1 == 0 {
          Task { @MainActor [weak self] in self?.mirror() }
        }
        return true
      }
      return mediaKeys && media(key, pressed, false)
    }
    guard outbound else { return false }
    if IsSecureEventInputEnabled() {
      if active { stop("Protected input. Sharing stopped.") }
      return false
    }
    if !active {
      guard type == .mouseMoved, lastReturn.duration(to: .now) > .milliseconds(500),
        event.getIntegerValueField(.mouseEventDeltaX) > 0,
        event.flags.intersection([.maskCommand, .maskShift, .maskControl, .maskAlternate]).isEmpty
      else { return false }
      let area = CGDisplayBounds(CGMainDisplayID())
      let fraction = (event.location.y - area.minY) / area.height
      guard abs(event.location.x - (area.maxX - 1)) <= 1, (0...1).contains(fraction),
        edge.accepts(fraction)
      else { return false }
      sourceBounds = area
      localFraction = fraction
      state = .controlling
      CGDisplayHideCursor(CGMainDisplayID())
      CGWarpMouseCursorPosition(CGPoint(x: area.midX, y: area.midY))
      channel.send(.enter(fraction))
      return true
    }
    switch type {
    case .mouseMoved, .leftMouseDragged, .rightMouseDragged:
      let dx = Int(event.getIntegerValueField(.mouseEventDeltaX))
      let dy = Int(event.getIntegerValueField(.mouseEventDeltaY))
      if dx != 0 || dy != 0 { channel.send(.move(dx, dy)) }
    case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp:
      channel.send(
        .button(
          type == .rightMouseDown || type == .rightMouseUp,
          type == .leftMouseDown || type == .rightMouseDown,
          Int(event.getIntegerValueField(.mouseEventClickState))))
    case .scrollWheel:
      channel.send(
        .scroll(
          Int(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2)),
          Int(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1))))
    case .keyDown, .keyUp, .flagsChanged:
      let key = UInt16(clamping: event.getIntegerValueField(.keyboardEventKeycode))
      if key == 53 && type == .keyDown {
        channel.send(.leave(localFraction))
        if state == .controlling { restore(localFraction) }
        return true
      }
      var down = type == .keyDown
      if type == .flagsChanged {
        let flags: [UInt16: CGEventFlags] = [
          54: .maskCommand, 55: .maskCommand, 56: .maskShift, 60: .maskShift, 58: .maskAlternate,
          61: .maskAlternate, 59: .maskControl, 62: .maskControl, 63: .maskSecondaryFn,
        ]
        guard let flag = flags[key] else { return false }
        down = event.flags.contains(flag)
      }
      channel.send(
        .key(
          key, down, event.flags.rawValue, event.getIntegerValueField(.keyboardEventAutorepeat) == 1
        ))
    default: return false
    }
    return true
  }
}
