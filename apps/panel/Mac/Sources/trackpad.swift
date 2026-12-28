import AppKit
import LinkKit

// vx-bot/NOTE: These are Quartz stream numbers, not NSEvent.Type. Quartz
// flattens the embedded HID record together with phase, velocity and progress.
// The gesture selectors are undocumented. Drop unknown combinations.
private enum GestureStream: Hashable {
  case rotate, magnify, navigate, smartZoom, desktop, fluid

  static let gesture: UInt32 = 29
  static let dock: UInt32 = 30
  static let fluidTouch: UInt32 = 31
  static let subtype = CGEventField(rawValue: 110)!
  static let phase = CGEventField(rawValue: 132)!
  static let motion = CGEventField(rawValue: 123)!
  static let zoom = CGEventField(rawValue: 113)!
  static let rotation = CGEventField(rawValue: 114)!
  static let direction = CGEventField(rawValue: 115)!
  static let progress = CGEventField(rawValue: 124)!

  init?(_ event: CGEvent) {
    let kind = event.getIntegerValueField(Self.subtype)
    switch (event.type.rawValue, kind) {
    case (Self.gesture, 5):
      guard abs(event.getDoubleValueField(Self.rotation)) <= 360 else { return nil }
      self = .rotate
    case (Self.gesture, 8):
      guard abs(event.getDoubleValueField(Self.zoom)) <= 32 else { return nil }
      self = .magnify
    case (Self.gesture, 16):
      guard [0, 1, 2, 4, 8].contains(event.getIntegerValueField(Self.direction)) else { return nil }
      self = .navigate
    case (Self.gesture, 22): self = .smartZoom
    case (Self.dock, 23):
      // A tap is already sent through the separate mouse path.
      guard event.getIntegerValueField(Self.motion) != 5,
        abs(event.getDoubleValueField(Self.progress)) <= 32
      else { return nil }
      self = .desktop
    case (Self.fluidTouch, 27): self = .fluid
    default: return nil
    }
  }

  static func clearRouting(_ event: CGEvent) {
    event.setIntegerValueField(.eventTargetProcessSerialNumber, value: 0)
    event.setIntegerValueField(.eventTargetUnixProcessID, value: 0)
    event.setIntegerValueField(.eventSourceUserData, value: 0)
  }

  func cancellation(_ original: CGEvent) -> CGEvent? {
    guard let event = original.copy() else { return nil }
    event.setIntegerValueField(Self.phase, value: 8)
    switch self {
    case .rotate: event.setDoubleValueField(Self.rotation, value: 0)
    case .magnify: event.setDoubleValueField(Self.zoom, value: 0)
    case .navigate: return nil
    case .desktop, .fluid: event.setIntegerValueField(CGEventField(rawValue: 134)!, value: 8)
    case .smartZoom: return nil
    }
    return event
  }
}

struct NativeGestureSource {
  static let eventMask: CGEventMask = [
    GestureStream.gesture, GestureStream.dock, GestureStream.fluidTouch,
  ]
  .reduce(0) { $0 | (1 << $1) }

  static func handles(_ type: CGEventType) -> Bool {
    type.rawValue < 64 && eventMask & (1 << type.rawValue) != 0
  }

  func capture(_ original: CGEvent) -> NativeGesture? {
    guard Self.handles(original.type), let event = original.copy() else { return nil }
    if event.type.rawValue == GestureStream.dock,
      event.getIntegerValueField(GestureStream.subtype) == 0,
      !DockHID.normalize(event)
    {
      return nil
    }
    guard GestureStream(event) != nil else { return nil }
    event.location = .zero
    GestureStream.clearRouting(event)
    guard let data = event.data else { return nil }
    return NativeGesture(data as Data)
  }
}

@MainActor
final class NativeGestureReceiver {
  private let deliver: (CGEvent) -> Void
  private let pinch: PinchDelivery
  private let rotation: RotationDelivery
  let pages: PreviewPageTurn
  private var deadline = ContinuousClock.now
  private var dock: DockSwipe
  private let isPreview: () -> Bool
  private var active = [GestureStream: CGEvent]()
  private var timeout: Task<Void, Never>?
  private var lastPoint = CGPoint.zero

  convenience init() {
    self.init(pinchInterval: .milliseconds(16), rotationInterval: .milliseconds(16)) {
      $0.post(tap: .cgSessionEventTap)
    }
  }

  init(
    dock: DockSwipe = DockSwipe(),
    pages: PreviewPageTurn = PreviewPageTurn(),
    pinchInterval: Duration = .zero,
    rotationInterval: Duration = .zero,
    isPreview: @escaping () -> Bool = {
      NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.Preview"
    },
    deliver: @escaping (CGEvent) -> Void
  ) {
    self.dock = dock
    self.pages = pages
    self.isPreview = isPreview
    self.deliver = deliver
    let rotation = RotationDelivery(interval: rotationInterval, deliver: deliver)
    self.rotation = rotation
    self.pinch = PinchDelivery(interval: pinchInterval, isPreview: isPreview) { event in
      let moving = event.getIntegerValueField(GestureStream.phase) == 2
      let delta = moving ? event.getDoubleValueField(GestureStream.zoom) : nil
      rotation.receive(event, change: delta, pinch: true)
    }
  }

  func scroll(
    _ packet: ScrollPacket, at point: CGPoint, forward: @escaping (ScrollPacket) -> Void = { _ in }
  ) {
    pages.observe(packet, at: point, forward: forward) { [weak self] direction in
      guard let self, let event = CGEvent(source: nil) else { return }
      event.type = CGEventType(rawValue: GestureStream.gesture)!
      event.flags = []
      event.setIntegerValueField(GestureStream.subtype, value: 16)
      event.setIntegerValueField(GestureStream.phase, value: 1)
      event.setIntegerValueField(GestureStream.direction, value: direction == .next ? 2 : 1)
      send(event, at: point)
    }
  }

  @discardableResult
  func receive(_ packet: NativeGesture, at point: CGPoint) -> Bool {
    guard point.x.isFinite, point.y.isFinite,
      let event = CGEvent(withDataAllocator: nil, data: packet.archive as CFData),
      let stream = GestureStream(event)
    else { return false }
    GestureStream.clearRouting(event)
    event.flags = []
    let phase = event.getIntegerValueField(GestureStream.phase)
    if stream != .magnify { pinch.finish() }
    // vx-bot/NOTE: Starting the next rotation or pinch must not force a
    // completed reversal into the same AppKit dispatch as its first change.
    if stream != .rotate && (stream != .magnify || active[.rotate] != nil) { rotation.finish() }
    if stream == .navigate {
      navigate(event, phase: phase, at: point)
      return true
    }
    if stream != .fluid { pages.cancel() }
    if phase & 1 != 0, let prior = active.removeValue(forKey: stream),
      let end = stream.cancellation(prior)
    {
      send(end, at: point)
    }
    if phase & 12 != 0 {
      active.removeValue(forKey: stream)
    } else if phase & 3 != 0 && stream != .smartZoom {
      active[stream] = event
    }
    send(event, at: point)
    lastPoint = point
    updateTimeout()
    return true
  }

  // One watchdog for the whole gesture instead of a new sleeping task per event.
  private func updateTimeout() {
    if active.isEmpty {
      timeout?.cancel()
      timeout = nil
      return
    }
    deadline = .now.advanced(by: .seconds(3))
    guard timeout == nil else { return }
    timeout = Task { [weak self] in
      while let due = self?.deadline {
        do { try await Task.sleep(until: due, clock: .continuous) } catch { return }
        guard !Task.isCancelled, let self else { return }
        if ContinuousClock.now >= self.deadline {
          self.cancel(at: self.lastPoint)
          return
        }
      }
    }
  }

  private func navigate(_ event: CGEvent, phase: Int64, at point: CGPoint) {
    let direction = event.getIntegerValueField(GestureStream.direction)
    // vx-bot/NOTE: A swipe is a discrete command. Preview treats a zero-direction
    // terminator as another previous page, even when the phase is cancelled.
    guard direction != 0, phase & 8 == 0 else { return }
    guard !pages.accompaniesScroll(at: event.timestamp) else { return }
    if isPreview() {
      if direction == 4 || direction == 8 {
        // Preview uses the vertical sign for page changes. Left advances, right returns.
        event.setIntegerValueField(GestureStream.direction, value: direction == 4 ? 2 : 1)
      }
    }
    send(event, at: point)
  }

  func deferButton(down: Bool, send: @escaping () -> Void) -> Bool {
    guard active[.rotate] == nil else { return false }
    return rotation.deferButton(down: down, send: send)
  }

  func finishPendingClick(discard: Bool = false) {
    rotation.finishPendingClick(discard: discard)
  }

  func finishRotation() {
    rotation.finish()
  }

  func cancel(at point: CGPoint) {
    rotation.cancel(discardMotion: active[.rotate] != nil || active[.magnify] != nil)
    pages.cancel()
    timeout?.cancel()
    timeout = nil
    let pending = active
    active.removeAll()
    for (stream, event) in pending {
      if let end = stream.cancellation(event) { send(end, at: point) }
    }
    pinch.finish()
  }

  private func send(_ event: CGEvent, at point: CGPoint) {
    event.location = point
    if event.type.rawValue == GestureStream.dock {
      dock.forward(event, phase: event.getIntegerValueField(GestureStream.phase)) {
        [deliver] event in
        event.timestamp = DispatchTime.now().uptimeNanoseconds
        deliver(event)
      }
      return
    }
    switch GestureStream(event) {
    case .magnify:
      pinch.receive(event)
    case .rotate:
      let moving = event.getIntegerValueField(GestureStream.phase) == 2
      rotation.receive(
        event, change: moving ? event.getDoubleValueField(GestureStream.rotation) : nil)
    default:
      event.timestamp = DispatchTime.now().uptimeNanoseconds
      deliver(event)
    }
  }
}
