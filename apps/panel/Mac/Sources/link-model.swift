import AppKit
import Combine
import DisplayKit
import LinkKit
import SystemConfiguration

import func Carbon.IsSecureEventInputEnabled

@MainActor
protocol UniversalChecking: AnyObject {
  func check(
    id: UUID, name: String, manual: Bool, completion: @escaping @MainActor (UniversalStatus) -> Void
  )
  func cancel(id: UUID)
  func cancelAll()
}

extension UniversalControl: UniversalChecking {}

@MainActor
final class LinkModel: ObservableObject {
  enum State { case idle, inviting, connecting, receiving, linked }
  @Published private(set) var state = State.idle
  @Published private(set) var pausedAll = false
  @Published var host = ""
  @Published var service = ""
  @Published var code = ""
  @Published private(set) var invitationInterval: ClosedRange<Date>?
  @Published private(set) var invitationError: String?
  @Published var receiver = false {
    didSet {
      guard oldValue != receiver else { return }
      code = ""
      invitationError = nil
    }
  }
  @Published var adding: Bool
  @Published var selected: UUID?
  @Published var targetMac: UUID?
  @Published var notice = ""
  @Published private(set) var nearby = [String]()
  @Published private(set) var discoveryNotice = ""
  @Published private(set) var peers: [TrustedPeer]
  @Published private(set) var online = Set<UUID>()
  @Published private(set) var universal = [UUID: UniversalStatus]()
  @Published private(set) var shares = [UUID: LinkShare]()
  @Published private(set) var attention = Set<UUID>()
  @Published private(set) var remote = [UUID: [RemoteLevels]]()
  @Published private(set) var mediaKeys = false
  @Published private(set) var accessible = AXIsProcessTrusted()

  var listen: (Channel, String, String) throws -> Void = { channel, code, name in
    try channel.listen(code: code, service: LinkDiscovery.invitation(name))
  }
  var presentTransfer: () -> Void = {}
  var levels: () -> [RemoteLevels] = { [] }
  var adjust: (String, Control, Double) -> Void = { _, _, _ in }
  var canMirror: () -> Bool = { false }
  var mirror: () -> Void = {}
  var media: (Int, Bool) -> Bool = { _, _ in false }
  var recordingShortcut: () -> Bool = { false }
  private let defaults: UserDefaults
  private let store: TrustStore
  private let connections: Connections
  private let discovery = LinkDiscovery()
  private var pairing: Pairing?
  private var browsing = false
  private var started = false
  private var suspensions = Set<Notification.Name>()
  private var observers: [NSObjectProtocol] = []
  private var timer: Task<Void, Never>?
  private var lastLevels = [UUID: [RemoteLevels]]()
  private var acknowledge = Set<UUID>()
  private let mediaTap = MediaKeyTap()
  private let control: (any UniversalChecking)?
  private let secureInput: () -> Bool
  private var checks = [UUID: UUID]()
  private var deferredChecks = Set<UUID>()

  init(
    defaults: UserDefaults = .standard, storage: TrustStore? = nil, pool: Connections? = nil,
    control: (any UniversalChecking)? = nil,
    secureInput: @escaping () -> Bool = { IsSecureEventInputEnabled() }
  ) {
    self.control = control
    self.secureInput = secureInput
    self.defaults = defaults
    pausedAll = defaults.bool(forKey: "panel.link.pausedAll")
    let store = storage ?? TrustStore(defaults: defaults)
    self.store = store
    connections = pool ?? Connections(store: store)
    peers = store.peers
    selected = store.peers.first?.id
    adding = store.peers.isEmpty
    connections.status = { [weak self] in self?.status($0, connected: $1) }
    connections.message = { [weak self] in self?.receive($1, from: $0) }
    connections.problem = { [weak self] id, reason in
      guard let self, let peer = self.peers.first(where: { $0.id == id }) else { return }
      self.notice = "\(peer.name) — \(reason)"
    }
    discovery.changed = { [weak self] names, problem in
      guard let self else { return }
      nearby = names
      discoveryNotice = problem ?? ""
      if !service.isEmpty && !names.contains(service) { service = "" }
    }
    mediaTap.media = { [weak self] in self?.media($0, $1) ?? false }
    mediaTap.canMirror = { [weak self] in self?.canMirror() ?? false }
    mediaTap.mirror = { [weak self] in self?.mirror() }
    mediaTap.interrupted = { [weak self] in self?.stopMedia() }
  }

  func start() {
    guard !started else { return }
    started = true
    let workspace = NSWorkspace.shared.notificationCenter
    observe(workspace, NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification)
    observe(
      workspace, NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification)
    observe(
      workspace, NSWorkspace.sessionDidResignActiveNotification,
      NSWorkspace.sessionDidBecomeActiveNotification)
    observe(
      DistributedNotificationCenter.default(), .init("com.apple.screenIsLocked"),
      .init("com.apple.screenIsUnlocked"))
    if pausedAll { suspensions.insert(Self.userPause) }
    if suspensions.isEmpty { connections.resume() }
    updateState()
  }

  private func observe(
    _ center: NotificationCenter, _ pause: Notification.Name, _ resume: Notification.Name
  ) {
    for event in [pause, resume] {
      observers.append(
        center.addObserver(forName: event, object: nil, queue: .main) { [weak self] _ in
          MainActor.assumeIsolated {
            self?.session(pause, paused: event == pause)
          }
        })
    }
  }

  private static let userPause = Notification.Name("app.vezham.panel.link.paused")
  func setPausedAll(_ paused: Bool) {
    guard pausedAll != paused else { return }
    pausedAll = paused
    defaults.set(paused, forKey: "panel.link.pausedAll")
    session(Self.userPause, paused: paused)
  }

  func session(_ reason: Notification.Name, paused: Bool) {
    if paused {
      suspensions.insert(reason)
      cancelPairing()
      discovery.stop()
      cancelChecks()
      connections.suspend()
    } else if suspensions.remove(reason) != nil && suspensions.isEmpty && started {
      connections.resume()
      discover(browsing)
    }
    configureMedia()
    updateState()
  }

  func shutdown() {
    started = false
    timer?.cancel()
    pairing?.cancel()
    discovery.stop()
    cancelChecks()
    connections.suspend()
    mediaTap.remove()
  }

  var localHost: String {
    if let name = SCDynamicStoreCopyLocalHostName(nil) as String? { return name + ".local" }
    return ProcessInfo.processInfo.hostName
  }

  func discover(_ visible: Bool) {
    browsing = visible
    guard visible && started && suspensions.isEmpty && pairing == nil && !receiver else {
      discovery.stop()
      nearby = []
      discoveryNotice = ""
      return
    }
    discovery.start()
  }

  func setMedia(_ enabled: Bool) {
    accessible = AXIsProcessTrusted()
    if enabled && !accessible {
      notice = "Enable Panel in Privacy & Security → Accessibility, then retry."
      return
    }
    mediaKeys = enabled
    notice = ""
    configureMedia()
    if mediaKeys == enabled { defaults.set(enabled, forKey: "panel.mediaKeys") }
  }

  private func configureMedia() {
    let trusted = AXIsProcessTrusted()
    if trusted != accessible { accessible = trusted }
    guard started, mediaKeys, suspensions.allSatisfy({ $0 == Self.userPause }) else {
      mediaTap.remove()
      return
    }
    if !trusted || !mediaTap.install() { stopMedia() }
  }

  private func stopMedia() {
    mediaTap.remove()
    mediaKeys = false
    notice = "Media Keys paused. Check Accessibility and Input Monitoring, then turn them on again."
  }

  func restoreMediaKeys() {
    if defaults.bool(forKey: "panel.mediaKeys") { setMedia(true) }
  }

  func invite() { pair(receiving: true) }
  func connect() { pair(receiving: false) }

  private func pair(receiving: Bool) {
    guard started, pairing == nil, suspensions.isEmpty else { return }
    let name = (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? localHost
    let exchange = Pairing(name: name, receiving: receiving)
    exchange.onSave = { [weak self] id, name, secret in
      guard let self else { throw CancellationError() }
      let peer = TrustedPeer(
        id: id, name: name, receiving: receiving, enabled: false)
      try store.save(peer, secret: secret)
    }
    exchange.onRollback = { [weak self] id in
      guard let self else { return }
      do { try store.forget(id) } catch { notice = error.localizedDescription }
      reload()
    }
    exchange.onCommit = { [weak self] id in
      guard let self, var peer = store.peers.first(where: { $0.id == id }) else { return }
      peer.enabled = true
      store.update(peer)
      selected = id
      reload()
    }
    exchange.onAuthenticated = { [weak self] in
      self?.invitationInterval = nil
      self?.code = ""
    }
    exchange.onEnd = { [weak self] reason in
      guard let self else { return }
      if receiving && !reason.isEmpty {
        finishPairing(invitationError: reason)
      } else {
        cancelPairing()
        if !reason.isEmpty { notice = reason }
      }
    }
    notice = ""
    discovery.stop()
    pairing = exchange
    invitationError = nil
    receiver = receiving
    state = receiving ? .inviting : .connecting
    do {
      if receiving {
        code = Channel.makeCode()
        let start = Date.now
        invitationInterval =
          start...start.addingTimeInterval(TimeInterval(Channel.invitationSeconds))
        try listen(exchange.channel, code, name)
      } else {
        let key = code
        code = ""
        if service.isEmpty {
          try exchange.channel.connect(
            host: host.trimmingCharacters(in: .whitespacesAndNewlines), code: key)
        } else {
          try exchange.channel.connect(service: service, code: key)
        }
      }
    } catch {
      if receiving {
        finishPairing(invitationError: "Cannot accept connections here.")
      } else {
        cancelPairing()
        notice = "Check the host and 24-character key."
      }
    }
  }

  func dismissInvitation() {
    if receiver { cancelPairing() }
  }

  func cancelPairing() {
    finishPairing(invitationError: nil)
  }

  private func finishPairing(invitationError: String?) {
    pairing?.cancel()
    pairing = nil
    host = ""
    code = ""
    service = ""
    invitationInterval = nil
    // vx-bot/NOTE: Never issue a new key in the background.
    receiver = invitationError != nil
    self.invitationError = invitationError
    adding = receiver || peers.isEmpty
    if adding { discover(browsing) }
    updateState()
    let pending = deferredChecks
    deferredChecks.removeAll()
    for peer in peers where pending.contains(peer.id) { checkUniversal(peer, manual: false) }
  }

  private func reload() {
    peers = store.peers
    if !peers.contains(where: { $0.id == selected }) { selected = peers.first?.id }
    adding = peers.isEmpty
    connections.refresh()
    updateState()
  }

  func setEnabled(_ peer: TrustedPeer, _ enabled: Bool) {
    guard var latest = peers.first(where: { $0.id == peer.id }) else { return }
    latest.enabled = enabled
    notice = ""
    store.update(latest)
    reload()
  }

  func forget(_ peer: TrustedPeer) {
    notice = ""
    do {
      try store.forget(peer.id)
    } catch { notice = error.localizedDescription }
    reload()
  }

  func retry(_ peer: TrustedPeer) {
    notice = ""
    connections.reconnect(peer.id)
  }

  private func updateState() {
    let next: State
    if pairing != nil {
      return
    } else if !started || !suspensions.isEmpty {
      next = .idle
    } else if peers.contains(where: { $0.enabled && !$0.receiving }) {
      next = .linked
    } else if peers.contains(where: \.enabled) {
      next = .receiving
    } else {
      next = .idle
    }
    if next != state { state = next }
  }

  private func reviewTransfer(_ id: UUID) {
    guard shares[id] != nil, pairing == nil else { return }
    targetMac = id
    adding = false
    presentTransfer()
  }

  private func status(_ id: UUID, connected: Bool) {
    if connected {
      guard started, suspensions.isEmpty,
        let peer = peers.first(where: { $0.id == id && $0.enabled }),
        online.insert(id).inserted
      else { return }
      shares[id] = LinkShare(
        peer: peer.name,
        allowed: { [weak self] in
          guard let self else { return false }
          return self.started && self.suspensions.isEmpty && self.online.contains(id)
            && !self.secureInput()
        },
        send: { [weak self] in self?.connections.send(.transfer($0), to: id) },
        attention: { [weak self] needed in
          if needed { self?.attention.insert(id) } else { self?.attention.remove(id) }
        })
      shares[id]?.showReview = { [weak self] in self?.reviewTransfer(id) }
      notice = ""
      if !peer.receiving {
        if pairing == nil {
          checkUniversal(peer, manual: false)
        } else {
          deferredChecks.insert(id)
        }
      }
      if timer == nil { poll() }
    } else {
      shares.removeValue(forKey: id)?.disconnect()
      attention.remove(id)
      online.remove(id)
      if online.isEmpty {
        timer?.cancel()
        timer = nil
      }
      if targetMac == id { targetMac = nil }
      deferredChecks.remove(id)
      checks[id] = nil
      control?.cancel(id: id)
      universal[id] = nil
      remote[id] = nil
      lastLevels[id] = nil
      acknowledge.remove(id)
    }
    publishLevels()
    updateState()
  }

  private func poll() {
    timer = Task { [weak self] in
      var tick = 0
      while !Task.isCancelled {
        do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
        guard let self else { return }
        tick += 1
        if !checks.isEmpty && (secureInput() || recordingShortcut()) {
          let pending = Array(checks.keys)
          checks.removeAll()
          control?.cancelAll()
          for id in pending { universal[id] = .busy }
        }
        if tick % 4 == 0 {
          configureMedia()
          for share in shares.values { share.expire() }
        }
        if tick % 4 == 0 || !acknowledge.isEmpty { publishLevels() }
      }
    }
  }

  private func publishLevels() {
    let receivers = peers.filter { $0.receiving && online.contains($0.id) }
    guard !receivers.isEmpty, suspensions.isEmpty else { return }
    let current = levels()
    for peer in receivers where acknowledge.remove(peer.id) != nil || lastLevels[peer.id] != current
    {
      lastLevels[peer.id] = current
      connections.send(.levels(current), to: peer.id)
    }
  }

  func checkUniversal(_ peer: TrustedPeer, manual: Bool = true) {
    let id = peer.id
    guard let control, started, suspensions.isEmpty, online.contains(id),
      let current = peers.first(where: { $0.id == id && $0.enabled && !$0.receiving }),
      checks[id] == nil
    else { return }
    guard pairing == nil, !secureInput(), !recordingShortcut() else {
      universal[id] = .busy
      return
    }
    guard
      !peers.contains(where: {
        $0.id != id && $0.name.caseInsensitiveCompare(current.name) == .orderedSame
      })
    else {
      universal[id] = .ambiguous
      return
    }
    // vx-bot/NOTE: A delayed result must never affect a newer session with the same Mac.
    let token = UUID()
    checks[id] = token
    universal[id] = .checking
    control.check(id: id, name: current.name, manual: manual) { [weak self] status in
      guard let self, checks[id] == token else { return }
      checks[id] = nil
      universal[id] = status
    }
  }

  private func cancelChecks() {
    deferredChecks.removeAll()
    checks.removeAll()
    control?.cancelAll()
    universal.removeAll()
  }

  func setRemote(_ peer: TrustedPeer, _ target: RemoteLevels, _ key: Control, _ value: Double) {
    guard online.contains(peer.id), (0...1).contains(value),
      let current = remote[peer.id]?.first(where: { $0.id == target.id }),
      current.supports(key), key != .mute || value == 0 || value == 1
    else { return }
    if let index = remote[peer.id]?.firstIndex(where: { $0.id == target.id }) {
      remote[peer.id]?[index] = current.changing(key, to: value)
    }
    connections.send(.adjust(target.id, key.rawValue, value), to: peer.id)
  }

  private func receive(_ message: Message, from id: UUID) {
    guard suspensions.isEmpty, online.contains(id),
      let peer = peers.first(where: { $0.id == id && $0.enabled })
    else { return }
    switch message {
    case .transfer(let wire):
      shares[id]?.receive(wire)
    case .levels(let values):
      guard !peer.receiving, RemoteLevels.valid(values) else { return }
      remote[id] = values
    case .adjust(let target, let raw, let value):
      guard peer.receiving, let key = Control(rawValue: raw), (0...1).contains(value),
        key != .mute || value == 0 || value == 1,
        lastLevels[id]?.contains(where: { $0.id == target && $0.supports(key) }) == true
      else { return }
      adjust(target, key, value)
      acknowledge.insert(id)
    default: break
    }
  }
}
