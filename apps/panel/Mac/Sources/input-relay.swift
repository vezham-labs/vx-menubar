import AppKit
import Combine
import LinkKit
import OSLog

import func Carbon.IsSecureEventInputEnabled

@MainActor
final class InputRelay {
  var send: (UUID, Message) -> Void = { _, _ in }
  var changed: () -> Void = {}
  var interrupted: () -> Void = {}
  var media: (Int, Bool, Bool) -> Bool = { _, _, _ in false }
  var canMirror: () -> Bool = { false }
  var mirror: () -> Void = {}

  private let log = Logger(subsystem: "app.vezham.panel", category: "LinkInput")
  private let tap = EventTap()
  private let target = RemotePointer()
  private let cursor = ControllerCursor()
  private var pending: TrustedPeer?
  private var activation: Task<Void, Never>?
  private var resign: AnyCancellable?
  private var routes = [TrustedPeer]()
  private var hosts = Set<UUID>()
  private var mediaKeys = false
  private var receiving: UUID?
  private(set) var controlling: TrustedPeer?
  private var displays = [CGRect]()
  private var sourceBounds = CGRect.zero
  private var localFraction = 0.5
  private var lastReturn = ContinuousClock.now

  init() {
    resign = NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)
      .sink { [weak self] _ in
        self?.cursor.relinquishFocus()
        self?.cancelEntry()
        self?.releaseController()
      }
    tap.filter = { [weak self] in self?.handle($0, $1) ?? false }
    tap.interrupted = { [weak self] in
      Task { @MainActor in
        self?.log.notice("Input tap interrupted")
        self?.interrupted()
      }
    }
  }

  func configure(routes: [TrustedPeer], hosts: Set<UUID>, mediaKeys: Bool) {
    if controlling == nil && pending == nil { cursor.release() }
    if let pending, !routes.contains(pending) { cancelEntry() }
    if let controlling, !routes.contains(controlling) {
      if IsSecureEventInputEnabled() {
        log.notice("Controller released for secure input")
      } else {
        log.notice("Controller released after route changed")
      }
      releaseController()
    }
    if let receiving, !hosts.contains(receiving) {
      if IsSecureEventInputEnabled() {
        log.notice("Receiver released for secure input")
      } else {
        log.notice("Receiver released after route changed")
      }
      releaseReceiver()
    }
    let reinstall =
      routes.isEmpty != self.routes.isEmpty || self.mediaKeys != mediaKeys
      || self.hosts.isEmpty != hosts.isEmpty
    self.hosts = hosts
    if !routes.isEmpty {
      displays = NSScreen.screens.compactMap { screen in
        guard
          let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
            as? CGDirectDisplayID
        else { return nil }
        return CGDisplayBounds(id)
      }
      if pending != nil && !displays.contains(sourceBounds) { cancelEntry() }
      if controlling != nil && !displays.contains(sourceBounds) {
        log.notice("Controller released after display layout changed")
        releaseController()
      }
    }
    self.routes = routes
    self.mediaKeys = mediaKeys
    guard reinstall else { return }
    if routes.isEmpty && hosts.isEmpty && !mediaKeys {
      tap.remove()
    } else if !tap.install(includeInput: !routes.isEmpty, escape: !hosts.isEmpty) {
      log.notice("Input tap installation failed")
      interrupted()
    }
  }

  func stop() {
    configure(routes: [], hosts: [], mediaKeys: false)
  }

  func drop(_ id: UUID) {
    if pending?.id == id { cancelEntry() }
    if controlling?.id == id {
      log.notice("Controller released after peer became unavailable")
      restore(localFraction)
    }
    if receiving == id {
      if IsSecureEventInputEnabled() {
        log.notice("Receiver released for secure input")
      } else {
        log.notice("Receiver released after peer became unavailable")
      }
      releaseReceiver()
    }
  }

  private func cancelEntry() {
    guard pending != nil else { return }
    activation?.cancel()
    activation = nil
    pending = nil
    cursor.release()
    lastReturn = .now
  }

  private func requestEntry(_ peer: TrustedPeer, area: CGRect, fraction: Double) {
    sourceBounds = area
    localFraction = fraction
    pending = peer
    // vx-bot/NOTE: AppKit activation can be deferred or denied. Never block the
    // event tap or forward input until the sender has secured its local cursor.
    activation = Task { @MainActor [weak self] in
      guard !Task.isCancelled, let self else { return }
      cursor.requestFocus()
      let deadline = ContinuousClock.now + .milliseconds(350)
      while !cursor.foreground() && ContinuousClock.now < deadline {
        do { try await Task.sleep(for: .milliseconds(8)) } catch { return }
      }
      guard !Task.isCancelled, pending == peer else { return }
      guard routes.contains(peer), displays.contains(area), receiving == nil,
        !IsSecureEventInputEnabled(), cursor.capture()
      else {
        log.notice("Controller retained local input because capture was unavailable")
        cancelEntry()
        return
      }
      pending = nil
      activation = nil
      controlling = peer
      changed()
      log.notice("Controller acquired local cursor and requested entry")
      send(peer.id, .enter(peer.edge.remote(fraction), peer.edge))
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
    send(id, .leave(0.5))
  }

  func returnHome(_ id: UUID, at y: Double) {
    guard let controlling, controlling.id == id else { return }
    log.notice("Controller returned at receiver request")
    restore(controlling.edge.home(y))
  }

  private func restore(_ fraction: Double) {
    guard let controlling else { return }
    self.controlling = nil
    let x = controlling.edge.isLeft ? sourceBounds.minX + 28 : sourceBounds.maxX - 28
    let y = sourceBounds.minY + max(0, min(1, fraction)) * (sourceBounds.height - 1)
    if !cursor.release(at: CGPoint(x: x, y: y)) {
      log.error("Controller could not fully restore the local cursor")
    }
    lastReturn = .now
    changed()
  }

  func receive(_ message: Message, from id: UUID) {
    if case .enter(let y, let edge) = message {
      if receiving == id {
        log.notice("Receiver released stale session after duplicate entry")
        releaseReceiver()
        return
      }
      guard hosts.contains(id), controlling == nil, receiving == nil, (0...1).contains(y) else {
        if !hosts.contains(id) {
          log.notice("Receiver rejected entry because input was unavailable")
        } else if controlling != nil || receiving != nil {
          log.notice("Receiver rejected entry while busy")
        } else {
          log.notice("Receiver rejected invalid entry")
        }
        send(id, .leave(y))
        return
      }
      cancelEntry()
      target.enter(at: y, from: edge)
      if target.active {
        log.notice("Receiver accepted entry")
        receiving = id
      } else {
        log.notice("Receiver rejected entry because its display was unavailable")
        send(id, .leave(y))
      }
      return
    }
    guard receiving == id, target.active else { return }
    switch message {
    case .leave:
      log.notice("Receiver released at controller request")
      target.release()
      receiving = nil
      lastReturn = .now
    case .move(let dx, let dy):
      if let y = target.move(dx, dy) {
        log.notice("Receiver returned control at the edge")
        receiving = nil
        lastReturn = .now
        send(id, .leave(y))
      }
    case .button(let right, let down, let count): target.button(right, down: down, count: count)
    case .scroll(let dx, let dy): target.scroll(dx, dy)
    case .key(let code, let down, let flags, let repeated):
      target.key(code, down: down, mask: flags, repeating: repeated)
    case .media(let code): _ = media(code, true, true)
    default: break
    }
  }

  private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
    if receiving != nil {
      if type == .keyDown && event.getIntegerValueField(.keyboardEventKeycode) == 53 {
        log.notice("Receiver cancelled input locally")
        releaseReceiver()
        return true
      }
      return false
    }
    if IsSecureEventInputEnabled() {
      cancelEntry()
      if controlling != nil { log.notice("Controller released for secure input") }
      releaseController()
      return false
    }
    if let pending {
      if type.rawValue == 14 { return false }
      if type == .mouseMoved {
        let distance =
          pending.edge.isLeft
          ? event.location.x - sourceBounds.minX : sourceBounds.maxX - event.location.x
        if distance < 8 { return true }
      }
      cancelEntry()
      return type == .keyDown && event.getIntegerValueField(.keyboardEventKeycode) == 53
    }
    if controlling != nil && !cursor.foreground() {
      releaseController()
      return false
    }
    if type.rawValue == 14 {
      guard let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == 8 else { return false }
      let key = (ns.data1 >> 16) & 65535
      let pressed = (ns.data1 >> 8) & 255 == 10
      guard [0, 1, 2, 3, 7].contains(key) else { return false }
      if let controlling {
        if pressed { send(controlling.id, .media(key)) }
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
    guard let id = controlling?.id else {
      guard type == .mouseMoved, lastReturn.duration(to: .now) > .milliseconds(500),
        event.flags.intersection([.maskCommand, .maskShift, .maskControl, .maskAlternate]).isEmpty
      else { return false }
      let dx = event.getIntegerValueField(.mouseEventDeltaX)
      guard
        let (area, fraction, left) = SourceEdge.match(
          point: event.location, dx: dx, displays: displays),
        let peer = routes.first(where: { $0.edge.isLeft == left && $0.edge.accepts(fraction) })
      else { return false }
      requestEntry(peer, area: area, fraction: fraction)
      return true
    }
    switch type {
    case .mouseMoved, .leftMouseDragged, .rightMouseDragged:
      let dx = Int(event.getIntegerValueField(.mouseEventDeltaX))
      let dy = Int(event.getIntegerValueField(.mouseEventDeltaY))
      if dx != 0 || dy != 0 { send(id, .move(dx, dy)) }
    case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp:
      send(
        id,
        .button(
          type == .rightMouseDown || type == .rightMouseUp,
          type == .leftMouseDown || type == .rightMouseDown,
          Int(event.getIntegerValueField(.mouseEventClickState))))
    case .scrollWheel:
      let delta = RemotePointer.scrollDelta(event)
      send(id, .scroll(delta.x, delta.y))
    case .keyDown, .keyUp, .flagsChanged:
      let key = UInt16(clamping: event.getIntegerValueField(.keyboardEventKeycode))
      if key == 53 && type == .keyDown {
        log.notice("Controller cancelled input locally")
        releaseController()
        return true
      }
      var down = type == .keyDown
      if type == .flagsChanged {
        guard let pressed = RemotePointer.modifierDown(key, flags: event.flags) else {
          return false
        }
        down = pressed
      }
      send(
        id,
        .key(
          key, down, event.flags.rawValue,
          event.getIntegerValueField(.keyboardEventAutorepeat) == 1))
    default: return false
    }
    return true
  }
}
