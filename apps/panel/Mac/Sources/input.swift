import AppKit
import IOKit.hidsystem
import LinkKit

enum TapInterruption {
  case timeout, user
}

@MainActor
protocol LinkInputTap: AnyObject {
  var filter: (CGEventType, CGEvent) -> Bool { get set }
  var interrupted: (TapInterruption) -> Void { get set }
  func install(includeInput: Bool, additional: CGEventMask) -> Bool
  func resumeAfterTimeout() -> Bool
  func remove()
}

@MainActor
final class EventTap: LinkInputTap {
  var filter: (CGEventType, CGEvent) -> Bool = { _, _ in false }
  var interrupted: (TapInterruption) -> Void = { _ in }
  private var port: CFMachPort?
  private var source: CFRunLoopSource?

  static func eventMask(includeInput: Bool) -> CGEventMask {
    var mask = CGEventMask(NSEvent.EventTypeMask.systemDefined.rawValue)
    if includeInput {
      mask |= NativeGestureSource.eventMask
      let types: [CGEventType] = [
        .mouseMoved, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
        .leftMouseDragged, .rightMouseDragged, .scrollWheel, .keyDown, .keyUp, .flagsChanged,
      ]
      for type in types { mask |= 1 << type.rawValue }
    }
    return mask
  }

  func install(includeInput: Bool, additional: CGEventMask = 0) -> Bool {
    remove()
    let mask = Self.eventMask(includeInput: includeInput) | additional
    guard
      let tap = CGEvent.tapCreate(
        tap: .cgSessionEventTap, place: .headInsertEventTap,
        options: .defaultTap, eventsOfInterest: mask,
        callback: { _, type, event, context in
          guard let context else { return Unmanaged.passUnretained(event) }
          let consumed = MainActor.assumeIsolated {
            let tap = Unmanaged<EventTap>.fromOpaque(context).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
              tap.interrupted(type == .tapDisabledByTimeout ? .timeout : .user)
              return false
            }
            return tap.filter(type, event)
          }
          return consumed ? nil : Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque())
    else { return false }
    guard let runSource = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
      CFMachPortInvalidate(tap)
      return false
    }
    CFRunLoopAddSource(CFRunLoopGetMain(), runSource, .commonModes)
    self.source = runSource
    port = tap
    CGEvent.tapEnable(tap: tap, enable: true)
    guard CGEvent.tapIsEnabled(tap: tap) else {
      remove()
      return false
    }
    return true
  }

  func resumeAfterTimeout() -> Bool {
    guard let port, CFMachPortIsValid(port), AXIsProcessTrusted() else { return false }
    CGEvent.tapEnable(tap: port, enable: true)
    return CGEvent.tapIsEnabled(tap: port)
  }

  isolated deinit { remove() }

  func remove() {
    if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
    if let port { CFMachPortInvalidate(port) }
    source = nil
    port = nil
  }
}

extension Edge {
  // vx-bot/NOTE: Quartz measures points from the top left. The fraction runs
  // along the edge, independent of the dimensions of the other Mac's display.
  func position(_ fraction: Double, in area: CGRect, inset: CGFloat) -> CGPoint {
    let x = max(0, area.width - 1)
    let y = max(0, area.height - 1)
    let offset = min(inset, (isVertical ? y : x) / 2)
    let progress = min(1, max(0, fraction))
    if isVertical {
      return CGPoint(
        x: area.minX + x * progress, y: area.minY + (self == .top ? offset : y - offset))
    }
    return CGPoint(x: area.minX + (isLeft ? offset : x - offset), y: area.minY + y * progress)
  }

  func fraction(at point: CGPoint, in area: CGRect) -> Double {
    let progress =
      isVertical
      ? (point.x - area.minX) / max(1, area.width - 1)
      : (point.y - area.minY) / max(1, area.height - 1)
    return min(1, max(0, progress))
  }
}

struct RemoteCursor {
  struct Press {
    let right: Bool
    let count: Int
    let number: UInt16
  }

  private(set) var point = CGPoint.zero
  private(set) var buttons: [Press] = []
  private var edge = Edge.full
  private var sequence: UInt16 = 0
  private var overshoot: CGFloat = 0
  private var returnAllowedAt = ContinuousClock.now

  mutating func enter(
    at fraction: Double, from edge: Edge, in area: CGRect, now: ContinuousClock.Instant = .now
  ) {
    self.edge = edge
    // vx-bot/NOTE: The first burst of trackpad motion can cross back over the entry
    // edge. Keep moving the pointer, but require a fresh outward push after handoff.
    returnAllowedAt = now + .milliseconds(200)
    overshoot = 0
    point = edge.opposite.position(fraction, in: area, inset: 12)
  }

  mutating func press(right: Bool, down: Bool, count: Int) -> Press? {
    overshoot = 0
    let index = buttons.firstIndex { $0.right == right }
    if !down {
      guard let index else { return nil }
      return buttons.remove(at: index)
    }
    guard index == nil else { return nil }
    sequence &+= 1
    let press = Press(right: right, count: min(3, max(1, count)), number: sequence)
    buttons.append(press)
    return press
  }

  mutating func move(
    _ x: Int, _ y: Int, in area: CGRect, now: ContinuousClock.Instant = .now
  ) -> Double? {
    let dx = CGFloat(max(-4096, min(4096, x)))
    let dy = CGFloat(max(-4096, min(4096, y)))
    let next = CGPoint(x: point.x + dx, y: point.y + dy)
    point.x = min(area.maxX - 1, max(area.minX, next.x))
    point.y = min(area.maxY - 1, max(area.minY, next.y))

    // vx-bot/NOTE: A drag or a pass along the edge must not prime an immediate return.
    let excess = edge.isVertical ? next.y - point.y : next.x - point.x
    let past = edge.isLeft || edge == .top ? excess : -excess
    let outward = edge.isVertical ? abs(dy) >= abs(dx) : abs(dx) >= abs(dy)
    if now >= returnAllowedAt && buttons.isEmpty && past > 0 && outward {
      overshoot += past
    } else {
      overshoot = 0
    }
    guard overshoot >= 5 else { return nil }
    return edge.fraction(at: point, in: area)
  }
}

struct RemoteKeys {
  struct Stroke {
    let code: UInt16
    let down: Bool
    let modifier: Bool
    let flags: CGEventFlags
    let repeating: Bool
  }

  private static let modifiers: [UInt16: (flag: CGEventFlags, side: UInt64)] = [
    54: (.maskCommand, UInt64(NX_DEVICERCMDKEYMASK)),
    55: (.maskCommand, UInt64(NX_DEVICELCMDKEYMASK)),
    56: (.maskShift, UInt64(NX_DEVICELSHIFTKEYMASK)),
    60: (.maskShift, UInt64(NX_DEVICERSHIFTKEYMASK)),
    58: (.maskAlternate, UInt64(NX_DEVICELALTKEYMASK)),
    61: (.maskAlternate, UInt64(NX_DEVICERALTKEYMASK)),
    59: (.maskControl, UInt64(NX_DEVICELCTLKEYMASK)),
    62: (.maskControl, UInt64(NX_DEVICERCTLKEYMASK)),
    63: (.maskSecondaryFn, 0),
  ]
  private static let allowed: CGEventFlags = [
    .maskShift, .maskControl, .maskAlternate, .maskCommand, .maskSecondaryFn, .maskNumericPad,
    .maskAlphaShift,
  ]
  private var held: [UInt16] = []

  static func modifierDown(_ code: UInt16, flags: CGEventFlags) -> Bool? {
    guard let modifier = modifiers[code] else { return nil }
    // vx-bot/NOTE: The common mask stays set when one of two Shift keys lifts.
    if modifiers.values.contains(where: {
      $0.flag == modifier.flag && flags.rawValue & $0.side != 0
    }) {
      return flags.rawValue & modifier.side != 0
    }
    return flags.contains(modifier.flag)
  }

  var flags: CGEventFlags {
    held.reduce(into: CGEventFlags()) { result, code in
      if let modifier = Self.modifiers[code] {
        result.formUnion(modifier.flag)
        result.formUnion(CGEventFlags(rawValue: modifier.side))
      }
    }
  }

  mutating func change(_ code: UInt16, down: Bool, mask: UInt64, repeating: Bool) -> Stroke? {
    guard code < 128 else { return nil }
    let modifier = Self.modifiers[code] != nil
    let index = held.firstIndex(of: code)
    if down {
      if repeating {
        guard !modifier, index != nil else { return nil }
      } else {
        guard index == nil else { return nil }
        held.append(code)
      }
    } else {
      guard let index else { return nil }
      held.remove(at: index)
    }
    var eventFlags = flags
    if !modifier { eventFlags.formUnion(CGEventFlags(rawValue: mask).intersection(Self.allowed)) }
    return Stroke(
      code: code, down: down, modifier: modifier, flags: eventFlags, repeating: down && repeating)
  }

  mutating func release() -> [Stroke] {
    guard !held.isEmpty else { return [] }
    let reversed = held.reversed()
    let order =
      reversed.filter { Self.modifiers[$0] == nil } + reversed.filter { Self.modifiers[$0] != nil }
    return order.compactMap { change($0, down: false, mask: 0, repeating: false) }
  }
}

extension ScrollPacket {
  // vx-bot/NOTE: Quartz and AppKit use different phase values. Keep the Quartz
  // codes on the wire, including zero-delta markers that delimit a swipe.
  private static let validPhases = Set(
    [CGScrollPhase.mayBegin, .began, .changed, .ended, .cancelled].map { Int64($0.rawValue) }
  )
  private static let validMomentumPhases = Set(
    [CGMomentumScrollPhase.none, .begin, .continuous, .end].map { Int64($0.rawValue) }
  )

  var canForward: Bool {
    guard (-4096...4096).contains(x), (-4096...4096).contains(y),
      phase == 0 || Self.validPhases.contains(phase), Self.validMomentumPhases.contains(momentum),
      phase == 0 || momentum == 0
    else { return false }
    return x != 0 || y != 0 || phase != 0 || momentum != 0
  }

  var interruption: ScrollPacket? {
    if phase == Int64(CGScrollPhase.mayBegin.rawValue) {
      return ScrollPacket(x: 0, y: 0, phase: Int64(CGScrollPhase.cancelled.rawValue))
    }
    // AppKit can synthesize an end with the next swipe's first delta if
    // an active pan is cancelled on return. Close it here with no movement.
    if phase == Int64(CGScrollPhase.began.rawValue)
      || phase == Int64(CGScrollPhase.changed.rawValue)
    {
      return ScrollPacket(x: 0, y: 0, phase: Int64(CGScrollPhase.ended.rawValue))
    }
    if momentum == Int64(CGMomentumScrollPhase.begin.rawValue)
      || momentum == Int64(CGMomentumScrollPhase.continuous.rawValue)
    {
      return ScrollPacket(x: 0, y: 0, momentum: Int64(CGMomentumScrollPhase.end.rawValue))
    }
    return nil
  }

  // Repair only the stream AppKit sees. Preview can still move a late delta
  // before a buffered lift. Once posted, that lift cannot be taken back.
  fileprivate func following(_ previous: ScrollPacket?) -> ScrollPacket? {
    guard let previous else { return self }
    let lifted =
      previous.phase == Int64(CGScrollPhase.ended.rawValue)
      || previous.phase == Int64(CGScrollPhase.cancelled.rawValue) || previous.momentum != 0
    let afterLift =
      lifted
      && (phase == Int64(CGScrollPhase.changed.rawValue)
        || phase == Int64(CGScrollPhase.ended.rawValue)
        || phase == Int64(CGScrollPhase.cancelled.rawValue))
    let momentumEnd = Int64(CGMomentumScrollPhase.end.rawValue)
    let afterMomentum =
      previous.momentum == momentumEnd
      && (momentum == momentumEnd || momentum == Int64(CGMomentumScrollPhase.continuous.rawValue))
    if afterLift || afterMomentum {
      // Standalone wheel motion carries both axes without starting another
      // gesture or arming a spurious cancellation on disconnect.
      return x == 0 && y == 0 ? nil : ScrollPacket(x: x, y: y)
    }
    if momentum == Int64(CGMomentumScrollPhase.begin.rawValue),
      previous.momentum != 0, previous.momentum != momentumEnd
    {
      guard x != 0 || y != 0 else { return nil }
      return ScrollPacket(x: x, y: y, momentum: Int64(CGMomentumScrollPhase.continuous.rawValue))
    }
    return self
  }

  func event(source: CGEventSource?) -> CGEvent? {
    guard canForward,
      let event = CGEvent(
        scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: Int32(y),
        wheel2: Int32(x), wheel3: 0)
    else { return nil }
    event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
    event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(y))
    event.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64(x))
    event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
    event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
    return event
  }
}

@MainActor
final class RemotePointer {
  private(set) var active = false
  private var cursor = RemoteCursor()
  private var keyboard = RemoteKeys()
  private var lastContact: ScrollPacket?
  private var lastMomentum: ScrollPacket?
  private let gestures: NativeGestureReceiver
  private let source = CGEventSource(stateID: .privateState)
  private let bounds: () -> CGRect
  private let post: (CGEvent) -> Void

  init(
    gestures: NativeGestureReceiver = NativeGestureReceiver(),
    bounds: @escaping () -> CGRect = { CGDisplayBounds(CGMainDisplayID()) },
    post: @escaping (CGEvent) -> Void = { $0.post(tap: .cghidEventTap) }
  ) {
    self.gestures = gestures
    self.bounds = bounds
    self.post = post
    gestures.pages.onPageGesture = { [weak self] point in
      self?.finishScroll(at: point, flags: [])
    }
  }

  func refreshPreview(canReceive: Bool, revalidate: (() -> Bool)? = nil) {
    gestures.pages.refreshPreview(canReceive: canReceive, revalidate: revalidate)
  }

  func enter(at fraction: Double, from edge: Edge) {
    release()
    let bounds = bounds()
    guard fraction.isFinite, !bounds.isEmpty else { return }
    cursor.enter(at: fraction, from: edge, in: bounds)
    active = true
    mouse(.mouseMoved)
    gestures.pages.moved(to: cursor.point)
  }

  private func mouse(_ kind: CGEventType, press: RemoteCursor.Press? = nil, delta: CGPoint = .zero)
  {
    guard
      let event = CGEvent(
        mouseEventSource: source, mouseType: kind, mouseCursorPosition: cursor.point,
        mouseButton: press?.right == true ? .right : .left)
    else { return }
    event.flags = keyboard.flags
    event.setIntegerValueField(.mouseEventDeltaX, value: Int64(delta.x.rounded()))
    event.setIntegerValueField(.mouseEventDeltaY, value: Int64(delta.y.rounded()))
    if let press {
      event.setIntegerValueField(.mouseEventClickState, value: Int64(press.count))
      event.setIntegerValueField(.mouseEventNumber, value: Int64(press.number))
      event.setDoubleValueField(
        .mouseEventPressure, value: kind == .leftMouseUp || kind == .rightMouseUp ? 0 : 1)
    }
    post(event)
  }

  func move(_ x: Int, _ y: Int) -> Double? {
    guard active else { return nil }
    gestures.finishPendingClick()
    let previous = cursor.point
    if let fraction = cursor.move(x, y, in: bounds()) {
      release()
      return fraction
    }
    guard cursor.point != previous else { return nil }
    gestures.finishRotation()
    gestures.pages.moved(to: cursor.point)
    let delta = CGPoint(x: cursor.point.x - previous.x, y: cursor.point.y - previous.y)
    if let press = cursor.buttons.last {
      mouse(press.right ? .rightMouseDragged : .leftMouseDragged, press: press, delta: delta)
    } else {
      mouse(.mouseMoved, delta: delta)
    }
    return nil
  }

  func button(_ right: Bool, down: Bool, count: Int) {
    guard active else { return }
    if cursor.buttons.isEmpty,
      gestures.deferButton(
        down: down,
        send: { [weak self] in
          self?.sendButton(right, down: down, count: count)
        })
    {
      return
    }
    gestures.finishRotation()
    sendButton(right, down: down, count: count)
  }

  private func sendButton(_ right: Bool, down: Bool, count: Int) {
    guard active, let press = cursor.press(right: right, down: down, count: count) else { return }
    gestures.pages.cancel()
    mouse(
      right ? (down ? .rightMouseDown : .rightMouseUp) : (down ? .leftMouseDown : .leftMouseUp),
      press: press)
  }

  nonisolated static func scrollPacket(_ event: CGEvent) -> ScrollPacket? {
    guard event.type == .scrollWheel else { return nil }
    let continuous = event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
    func axis(_ point: CGEventField, _ fixed: CGEventField, _ line: CGEventField) -> Int {
      scrollPoints(
        points: event.getIntegerValueField(point), fixed: event.getDoubleValueField(fixed),
        lines: event.getIntegerValueField(line), continuous: continuous)
    }
    let packet = ScrollPacket(
      x: axis(
        .scrollWheelEventPointDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis2,
        .scrollWheelEventDeltaAxis2),
      y: axis(
        .scrollWheelEventPointDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis1,
        .scrollWheelEventDeltaAxis1),
      phase: event.getIntegerValueField(.scrollWheelEventScrollPhase),
      momentum: event.getIntegerValueField(.scrollWheelEventMomentumPhase))
    return packet.canForward ? packet : nil
  }

  nonisolated static func scrollPoints(points: Int64, fixed: Double, lines: Int64, continuous: Bool)
    -> Int
  {
    if points != 0 { return Int(max(-4096, min(4096, points))) }
    let delta = fixed.isFinite && fixed != 0 ? fixed : Double(lines)
    let pixels = continuous ? delta : delta * 10
    return Int(max(-4096, min(4096, pixels.rounded())))
  }

  func scroll(_ packet: ScrollPacket) {
    guard active, packet.canForward else { return }
    gestures.finishRotation()
    let point = cursor.point
    let flags = keyboard.flags
    // Preview may buffer, reorder or consume a contact. Timestamp events
    // in delivery order and interrupt only streams that reached macOS.
    let forward = { [weak self] (packet: ScrollPacket) in
      guard let self, self.active else { return }
      // vx-bot/NOTE: A tentative contact can coexist with momentum. Close the
      // old coast only on a confirmed pan and keep its late tail off the new contact.
      if packet.phase == Int64(CGScrollPhase.began.rawValue),
        let end = self.lastMomentum?.interruption
      {
        self.postScroll(end, at: point, flags: flags)
      }
      let previous =
        packet.momentum == 0 ? self.lastContact ?? self.lastMomentum : self.lastMomentum
      guard let sample = packet.following(previous) else { return }
      self.postScroll(sample, at: point, flags: flags)
    }
    if cursor.buttons.isEmpty && flags.isEmpty {
      gestures.scroll(packet, at: point, forward: forward)
    } else {
      forward(packet)
    }
  }

  // When Preview takes over, AppKit never gets the new pan's begin.
  // Close only phases it actually received, in the same order as on exit.
  private func finishScroll(at point: CGPoint, flags: CGEventFlags) {
    guard active else { return }
    if let end = lastMomentum?.interruption { postScroll(end, at: point, flags: flags) }
    if let end = lastContact?.interruption { postScroll(end, at: point, flags: flags) }
  }

  private func postScroll(_ sample: ScrollPacket, at point: CGPoint, flags: CGEventFlags) {
    guard let event = sample.event(source: source) else { return }
    if sample.phase != 0 { lastContact = sample }
    if sample.momentum != 0 { lastMomentum = sample }
    event.location = point
    event.flags = flags
    post(event)
  }

  func gesture(_ packet: NativeGesture) {
    guard active else { return }
    // vx-bot/NOTE: A page swipe may include simultaneous scroll and gesture streams.
    gestures.receive(packet, at: cursor.point)
  }

  nonisolated static func modifierDown(_ code: UInt16, flags: CGEventFlags) -> Bool? {
    RemoteKeys.modifierDown(code, flags: flags)
  }

  func key(_ code: UInt16, down: Bool, mask: UInt64, repeating: Bool) {
    gestures.finishPendingClick()
    guard active, let stroke = keyboard.change(code, down: down, mask: mask, repeating: repeating)
    else { return }
    gestures.finishRotation()
    gestures.pages.cancel()
    send(stroke)
  }

  private func send(_ stroke: RemoteKeys.Stroke) {
    guard
      let event = CGEvent(
        keyboardEventSource: source, virtualKey: stroke.code, keyDown: stroke.down)
    else { return }
    if stroke.modifier { event.type = .flagsChanged }
    event.flags = stroke.flags
    event.setIntegerValueField(.keyboardEventAutorepeat, value: stroke.repeating ? 1 : 0)
    post(event)
  }

  func release() {
    guard active else { return }
    gestures.cancel(at: cursor.point)
    finishScroll(at: cursor.point, flags: keyboard.flags)
    lastMomentum = nil
    lastContact = nil
    for press in cursor.buttons.reversed() {
      button(press.right, down: false, count: press.count)
    }
    releaseKeyboard()
    active = false
  }

  // Only the linked sender's held keys may modify its media actions.
  var mediaModifiers: NSEvent.ModifierFlags {
    NSEvent.ModifierFlags(rawValue: UInt(keyboard.flags.rawValue))
  }

  // End only previously accepted strokes. A drag or scroll can outlive keyboard access.
  func releaseKeyboard() {
    // vx-bot/NOTE: Secure Input releases held modifiers. Never replay a
    // pending modified press into the new focus as a plain click.
    if !keyboard.flags.isEmpty { gestures.finishPendingClick(discard: true) }
    for stroke in keyboard.release() { send(stroke) }
  }
}

enum SourceEdge {
  static func match(point: CGPoint, dx: Int64, dy: Int64 = 0, displays: [CGRect])
    -> (area: CGRect, fraction: Double, edge: Edge)?
  {
    guard dx != 0 || dy != 0, point.x.isFinite, point.y.isFinite else { return nil }
    for area in displays where !area.isEmpty && area.contains(point) {
      let edge: Edge
      var outside = point
      // vx-bot/NOTE: Prefer the stronger motion at a corner. Probe just beyond
      // the boundary to keep the shared part of any local monitor seam local.
      if dy.magnitude > dx.magnitude, dy < 0, point.y < area.minY + 1 {
        edge = .top
        outside.y = area.minY - 0.5
      } else if dy.magnitude > dx.magnitude, dy > 0, point.y >= area.maxY - 1 {
        edge = .bottom
        outside.y = area.maxY
      } else if dx < 0, point.x < area.minX + 1 {
        edge = .left
        outside.x = area.minX - 0.5
      } else if dx > 0, point.x >= area.maxX - 1 {
        edge = .full
        outside.x = area.maxX
      } else {
        continue
      }
      guard !displays.contains(where: { $0.contains(outside) }) else { continue }
      return (area, edge.fraction(at: point, in: area), edge)
    }
    return nil
  }
}
