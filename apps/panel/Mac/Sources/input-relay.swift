import AppKit
import Carbon.HIToolbox
import Combine
import IOKit.hidsystem
import LinkKit
import OSLog

import func Carbon.IsSecureEventInputEnabled

struct LinkMediaKey {
  let code: Int
  let down: Bool
  let repeating: Bool

  // A held mute key toggles only once. Local routing still decides whether macOS owns it.
  var shouldAdjust: Bool { down && !(code == 7 && repeating) }

  let adjustment: MediaAdjustment

  init?(data: Int, modifiers: NSEvent.ModifierFlags = []) {
    code = (data >> 16) & 65_535
    let state = (data >> 8) & 255
    guard state == 10 || state == 11, let adjustment = MediaAdjustment(code, modifiers: modifiers)
    else { return nil }
    self.adjustment = adjustment
    down = state == 10
    repeating = data & 1 != 0
  }
}

// Contact and momentum can overlap. Keep each on its original Mac. On
// return the receiver has already closed both streams, so consume their tails.
struct ScrollHandoff {
  enum Destination { case local, remote, discard }

  private struct Stream {
    var destination: Destination
    var endedAt: CGEventTimestamp?

    func recent(at time: CGEventTimestamp) -> Destination? {
      guard let endedAt else { return destination }
      guard time >= endedAt, Duration.nanoseconds(time - endedAt) < PreviewLift.cutoff
      else { return nil }
      return destination
    }
  }

  private var contact: Stream?
  private var coast: Stream?
  private var pendingLift: Stream?

  mutating func returned() {
    if contact?.destination == .remote { contact?.destination = .discard }
    if coast?.destination == .remote { coast?.destination = .discard }
    if pendingLift?.destination == .remote { pendingLift?.destination = .discard }
  }

  mutating func destination(for packet: ScrollPacket, at time: CGEventTimestamp, remote: Bool)
    -> Destination
  {
    let here: Destination = remote ? .remote : .local
    if packet.momentum != 0 {
      let begin = packet.momentum == Int64(CGMomentumScrollPhase.begin.rawValue)
      let end = packet.momentum == Int64(CGMomentumScrollPhase.end.rawValue)
      // An old end can arrive after the next lift. Deliver it to the old
      // coast and leave the new lift available for its first momentum event.
      let lifted = pendingLift?.recent(at: time)
      if coast?.recent(at: time) == nil || (begin && coast?.endedAt != nil)
        || (!end && lifted != nil)
      {
        coast = Stream(destination: lifted ?? here)
        pendingLift = nil
      }
      if end && coast?.endedAt == nil { coast?.endedAt = time }
      return coast?.destination ?? here
    }

    // Phase-free mouse wheels always follow the current pointer.
    guard packet.phase != 0 else { return here }
    let began = packet.phase == Int64(CGScrollPhase.began.rawValue)
    if began || packet.phase == Int64(CGScrollPhase.mayBegin.rawValue)
      || contact?.recent(at: time) == nil
    {
      contact = Stream(destination: here)
      if began && coast?.endedAt == nil { coast?.endedAt = time }
    }
    let owner = contact?.destination ?? here
    if packet.phase == Int64(CGScrollPhase.cancelled.rawValue) {
      contact = nil
    } else if packet.phase == Int64(CGScrollPhase.ended.rawValue), contact?.endedAt == nil {
      contact?.endedAt = time
      // A tentative touch may start and cancel before momentum arrives.
      pendingLift = contact
    }
    return owner
  }
}

@MainActor
final class InputRelay {
  var send: (UUID, Message) -> Void = { _, _ in }
  var changed: () -> Void = {}
  enum Failure {
    case unavailable, user, repeatedTimeout

    var message: String {
      switch self {
      case .unavailable: "Input paused. Check Accessibility and Input Monitoring, then retry."
      case .user: "macOS stopped input sharing. Choose Retry input when you want to resume."
      case .repeatedTimeout:
        "Input paused after repeated timeouts. Retry when this Mac is responsive."
      }
    }
  }

  var interrupted: (Failure) -> Void = { _ in }
  var secureInput: () -> Bool = { IsSecureEventInputEnabled() }
  private var securePeers = Set<UUID>()
  var pauseAll: () -> Void = {}
  var media: (MediaAdjustment, Bool, Bool) -> Bool = { _, _, _ in false }
  var canMirror: () -> Bool = { false }
  var mirror: () -> Void = {}

  private let log = Logger(subsystem: "app.vezham.panel", category: "LinkInput")
  let edgeDrop = EdgeDrop()
  private let tap: any LinkInputTap
  private var userStopPending = false
  private var lastRecovery: ContinuousClock.Instant?
  private(set) var pendingInterruption: Task<Void, Never>?
  private let target: RemotePointer
  private let trackpad = NativeGestureSource()
  private let cursor: ControllerCursor
  private var scroll = ScrollHandoff()
  private var forwardedKeys = Set<UInt16>()
  private var resign: AnyCancellable?
  private var routes = [TrustedPeer]()
  private var hosts = Set<UUID>()
  private var mediaKeys = false
  private(set) var receiving: UUID?
  private(set) var controlling: TrustedPeer?
  private var displays = [CGRect]()
  private var sourceBounds = CGRect.zero
  private var localFraction = 0.5
  private var lastReturn = ContinuousClock.now

  init(
    target: RemotePointer = RemotePointer(), tap: any LinkInputTap = EventTap(),
    cursor: ControllerCursor = ControllerCursor()
  ) {
    self.cursor = cursor
    self.target = target
    self.tap = tap
    resign = NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)
      .sink { [weak self] _ in
        guard self?.cursor.detached == true else { return }
        self?.releaseController()
      }
    tap.filter = { [weak self] in self?.handle($0, $1) ?? false }
    tap.interrupted = { [weak self] reason in
      self?.scheduleInterruption(reason)
    }
  }

  // Leave the callback before touching the port or returning a remote cursor.
  // A user stop supersedes a pending timeout, never the other way around.
  private func scheduleInterruption(_ reason: TapInterruption) {
    if pendingInterruption != nil && reason == .timeout { return }
    userStopPending = reason == .user
    pendingInterruption?.cancel()
    pendingInterruption = Task { @MainActor [weak self] in
      guard let self, !Task.isCancelled else { return }
      pendingInterruption = nil
      userStopPending = false
      edgeDrop.check([])
      releaseController()
      releaseReceiver()
      guard reason == .timeout else {
        log.notice("Input tap disabled by user request")
        interrupted(.user)
        return
      }
      let now = ContinuousClock.now
      if let lastRecovery, now - lastRecovery < .seconds(30) {
        log.notice("Input tap timed out again within 30 seconds")
        interrupted(.repeatedTimeout)
        return
      }
      guard tap.resumeAfterTimeout() else {
        log.notice("Input tap unavailable after timeout")
        interrupted(.unavailable)
        return
      }
      lastRecovery = now
      lastReturn = now
      log.notice("Input tap resumed after timeout")
    }
  }

  private func cancelInterruption() {
    pendingInterruption?.cancel()
    pendingInterruption = nil
  }

  func configure(routes: [TrustedPeer], hosts: Set<UUID>, mediaKeys: Bool) {
    if controlling == nil { cursor.release() }
    if let controlling, !routes.contains(controlling) {
      log.notice("Controller released after route changed")
      releaseController()
    }
    if let receiving, !hosts.contains(receiving) {
      log.notice("Receiver released after route changed")
      releaseReceiver()
    }
    let reinstall =
      routes.isEmpty != self.routes.isEmpty || (routes.isEmpty && self.mediaKeys != mediaKeys)
    if hosts.isEmpty { target.refreshPreview(canReceive: false) }
    self.hosts = hosts
    if !routes.isEmpty {
      displays = NSScreen.screens.compactMap { screen in
        guard
          let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
            as? CGDirectDisplayID
        else { return nil }
        return CGDisplayBounds(id)
      }
      if controlling != nil && !displays.contains(sourceBounds) {
        log.notice("Controller released after display layout changed")
        releaseController()
      }
    }
    edgeDrop.check(routes)
    if routes.isEmpty {
      scroll = ScrollHandoff()
      forwardedKeys.removeAll()
    }
    self.routes = routes
    self.mediaKeys = mediaKeys
    guard reinstall else { return }
    if userStopPending {
      tap.remove()
      return
    }
    cancelInterruption()
    if routes.isEmpty && !mediaKeys {
      tap.remove()
    } else if !tap.install(includeInput: !routes.isEmpty, additional: 0) {
      log.notice("Input tap installation failed")
      interrupted(.unavailable)
    }
  }

  func refreshPreview(requests: Set<UUID>, localSecure: Bool) {
    let available =
      controlling == nil && !localSecure
      && hosts.contains { id in
        requests.contains(id) && !securePeers.contains(id) && (receiving == nil || receiving == id)
      }
    guard available, let receiving else {
      target.refreshPreview(canReceive: available)
      return
    }
    target.refreshPreview(canReceive: true) { [weak self] in
      guard let self else { return false }
      return self.receiving == receiving && self.target.active && self.controlling == nil
        && self.hosts.contains(receiving) && !self.securePeers.contains(receiving)
        && !self.secureInput()
    }
  }

  func updateKeyboard(localSecure: Bool, securePeers: Set<UUID>) {
    self.securePeers = securePeers
    if localSecure { target.refreshPreview(canReceive: false) }
    if let receiving, localSecure || securePeers.contains(receiving) {
      target.releaseKeyboard()
    }
  }

  func stop() {
    if !userStopPending { cancelInterruption() }
    securePeers.removeAll()
    configure(routes: [], hosts: [], mediaKeys: false)
  }

  func drop(_ id: UUID) {
    if controlling?.id == id {
      log.notice("Controller released after peer became unavailable")
      restore(localFraction)
    }
    if receiving == id {
      log.notice("Receiver released after peer became unavailable")
      releaseReceiver()
    }
  }

  private func releaseController() {
    guard let id = controlling?.id else { return }
    restore(localFraction)
    send(id, .leave(0.5))
  }

  private func releaseReceiver() {
    guard let id = receiving else { return }
    target.release()
    receiving = nil
    lastReturn = .now
    changed()
    send(id, .leave(0.5))
  }

  func returnHome(_ id: UUID, at fraction: Double) {
    guard let controlling, controlling.id == id else { return }
    log.notice("Controller returned at receiver request")
    restore((0...1).contains(fraction) ? controlling.edge.home(fraction) : localFraction)
  }

  private func restore(_ fraction: Double) {
    guard let controlling else { return }
    scroll.returned()
    self.controlling = nil
    let point = controlling.edge.position(fraction, in: sourceBounds, inset: 28)
    if !cursor.release(at: point) {
      log.error("Controller could not fully restore the local cursor")
    }
    lastReturn = .now
    changed()
  }

  func receive(_ message: Message, from id: UUID, previewRequests: Set<UUID> = []) {
    if case .enter(let fraction, let edge) = message {
      if receiving == id {
        log.notice("Receiver released stale session after duplicate entry")
        releaseReceiver()
        return
      }
      guard hosts.contains(id), controlling == nil, receiving == nil, (0...1).contains(fraction)
      else {
        if !hosts.contains(id) {
          log.notice("Receiver rejected entry because input was unavailable")
        } else if controlling != nil || receiving != nil {
          log.notice("Receiver rejected entry while busy")
        } else {
          log.notice("Receiver rejected invalid entry")
        }
        send(id, .leave((0...1).contains(fraction) ? fraction : 0.5))
        return
      }
      target.enter(at: fraction, from: edge)
      if target.active {
        log.notice("Receiver accepted entry")
        receiving = id
        // vx-bot/NOTE: Standby may have been prepared for a different Mac.
        // Recheck the accepted sender before the next input packet arrives.
        refreshPreview(requests: previewRequests, localSecure: secureInput())
        changed()
      } else {
        log.notice("Receiver rejected entry because its display was unavailable")
        send(id, .leave(fraction))
      }
      return
    }
    guard receiving == id, target.active else { return }
    // Check again at delivery. A password field can gain focus while input is in flight.
    if secureInput() || securePeers.contains(id) {
      target.releaseKeyboard()
      switch message {
      case .key, .media: return
      default: break
      }
    }
    switch message {
    case .leave:
      log.notice("Receiver released at controller request")
      target.release()
      receiving = nil
      lastReturn = .now
      changed()
    case .move(let dx, let dy):
      if let fraction = target.move(dx, dy) {
        log.notice("Receiver returned control at the edge")
        receiving = nil
        lastReturn = .now
        changed()
        send(id, .leave(fraction))
      }
    case .button(let right, let down, let count): target.button(right, down: down, count: count)
    case .scroll(let packet): target.scroll(packet)
    case .gesture(let packet): target.gesture(packet)
    case .key(let code, let down, let flags, let repeated):
      target.key(code, down: down, mask: flags, repeating: repeated)
    case .media(let code):
      if let command = MediaAdjustment(code, modifiers: target.mediaModifiers) {
        _ = media(command, true, true)
      }
    default: break
    }
  }

  static func isPauseShortcut(_ key: UInt16, flags: CGEventFlags) -> Bool {
    let relevant: CGEventFlags = [.maskCommand, .maskShift, .maskControl, .maskAlternate]
    return key == kVK_Delete
      && flags.intersection(relevant) == [.maskCommand, .maskControl, .maskAlternate]
  }

  @discardableResult
  private func checkPauseShortcut(_ event: CGEvent) -> Bool {
    let code = UInt16(clamping: event.getIntegerValueField(.keyboardEventKeycode))
    guard Self.isPauseShortcut(code, flags: event.flags) else { return false }
    releaseController()
    Task { @MainActor [weak self] in self?.pauseAll() }
    return true
  }

  enum KeyboardAction { case local, suppress, forward }

  // Leave local secure entry entirely to macOS. With a remote-only lock, avoid
  // accidentally typing into a background window on the controlling Mac.
  static func keyboardAction(localSecure: Bool, remoteSecure: Bool) -> KeyboardAction {
    if localSecure { return .local }
    return remoteSecure ? .suppress : .forward
  }

  private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
    if receiving != nil { return false }
    if type == .scrollWheel {
      let id = controlling?.id
      guard let packet = RemotePointer.scrollPacket(event) else { return id != nil }
      switch scroll.destination(for: packet, at: event.timestamp, remote: id != nil) {
      case .local: return false
      case .discard: return true
      case .remote:
        if let id { send(id, .scroll(packet.recordingContactTime(at: event.timestamp))) }
        return true
      }
    }
    let systemKey = type.rawValue == NSEvent.EventType.systemDefined.rawValue
    let localSecure = secureInput()
    if systemKey || type == .keyDown || type == .keyUp || type == .flagsChanged {
      let remoteSecure = controlling.map { securePeers.contains($0.id) } ?? false
      switch Self.keyboardAction(localSecure: localSecure, remoteSecure: remoteSecure) {
      case .local:
        forwardedKeys.removeAll()
        return false
      case .suppress:
        if type == .keyDown { checkPauseShortcut(event) }
        return true
      case .forward: break
      }
    }
    if systemKey {
      guard let ns = NSEvent(cgEvent: event), ns.type == .systemDefined,
        ns.subtype.rawValue == NX_SUBTYPE_AUX_CONTROL_BUTTONS,
        let key = LinkMediaKey(data: ns.data1, modifiers: NSEvent.modifierFlags)
      else { return false }
      // vx-bot/NOTE: While controlling, the receiver owns brightness and sound.
      // The sender's Media Keys switch applies only to its local displays.
      if let controlling {
        if key.shouldAdjust { send(controlling.id, .media(key.code)) }
        return true
      }
      if mediaKeys, key.code == 3,
        ns.modifierFlags.intersection([.command, .option, .control, .shift]) == .command
      {
        guard canMirror() else { return false }
        if key.down && !key.repeating {
          Task { @MainActor [weak self] in self?.mirror() }
        }
        return true
      }
      return mediaKeys && media(key.adjustment, key.shouldAdjust, false)
    }
    guard let id = controlling?.id else {
      // vx-bot/NOTE: The receiver already released keys held across the edge.
      // Ignore only their trailing repeats and key-up. A new press belongs here.
      if !forwardedKeys.isEmpty, type == .keyDown || type == .keyUp {
        let key = UInt16(clamping: event.getIntegerValueField(.keyboardEventKeycode))
        if type == .keyDown, event.getIntegerValueField(.keyboardEventAutorepeat) == 1 {
          return forwardedKeys.contains(key)
        }
        let forwarded = forwardedKeys.remove(key) != nil
        return type == .keyUp && forwarded
      }
      if type == .leftMouseUp { edgeDrop.release() }
      if type == .leftMouseDragged {
        let hit = SourceEdge.match(
          point: event.location, dx: event.getIntegerValueField(.mouseEventDeltaX),
          dy: event.getIntegerValueField(.mouseEventDeltaY), displays: displays)
        let route = hit.flatMap { hit in
          routes.first { $0.edge.overlaps(hit.edge) && $0.edge.accepts(hit.fraction) }
        }
        edgeDrop.move(to: route)
        return false
      }
      guard type == .mouseMoved, lastReturn.duration(to: .now) > .milliseconds(500),
        event.flags.intersection([.maskCommand, .maskShift, .maskControl, .maskAlternate]).isEmpty
      else { return false }
      let dx = event.getIntegerValueField(.mouseEventDeltaX)
      let dy = event.getIntegerValueField(.mouseEventDeltaY)
      guard
        let (area, fraction, edge) = SourceEdge.match(
          point: event.location, dx: dx, dy: dy, displays: displays),
        let peer = routes.first(where: { $0.edge.overlaps(edge) && $0.edge.accepts(fraction) })
      else { return false }
      guard cursor.capture(at: CGPoint(x: area.midX, y: area.midY)) else {
        log.notice("Controller retained local input because cursor positioning failed")
        lastReturn = .now
        return false
      }
      sourceBounds = area
      localFraction = fraction
      target.refreshPreview(canReceive: false)
      controlling = peer
      changed()
      log.notice(
        "Controller requested entry with cursor detached: \(self.cursor.detached, privacy: .public)"
      )
      send(peer.id, .enter(peer.edge.remote(fraction), peer.edge))
      return true
    }
    if NativeGestureSource.handles(type) {
      guard let packet = trackpad.capture(event) else { return false }
      send(id, .gesture(packet))
      return true
    }
    switch type {
    case .mouseMoved, .leftMouseDragged, .rightMouseDragged:
      let dx = Int(event.getIntegerValueField(.mouseEventDeltaX))
      let dy = Int(event.getIntegerValueField(.mouseEventDeltaY))
      guard cursor.hold() else {
        log.notice("Controller released after cursor positioning failed")
        releaseController()
        return false
      }
      if dx != 0 || dy != 0 { send(id, .move(dx, dy)) }
    case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp:
      send(
        id,
        .button(
          type == .rightMouseDown || type == .rightMouseUp,
          type == .leftMouseDown || type == .rightMouseDown,
          Int(event.getIntegerValueField(.mouseEventClickState))))
    case .keyDown, .keyUp, .flagsChanged:
      if type == .keyDown && checkPauseShortcut(event) { return true }
      let key = UInt16(clamping: event.getIntegerValueField(.keyboardEventKeycode))
      var down = type == .keyDown
      if type == .flagsChanged {
        guard let pressed = RemotePointer.modifierDown(key, flags: event.flags) else {
          return false
        }
        down = pressed
      }
      let repeating = event.getIntegerValueField(.keyboardEventAutorepeat) == 1
      if type == .keyDown, !repeating {
        forwardedKeys.insert(key)
      } else if type == .keyUp {
        forwardedKeys.remove(key)
      }
      send(id, .key(key, down, event.flags.rawValue, repeating))
    default: return false
    }
    return true
  }
}
