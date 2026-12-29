import AppKit
import Combine
import DisplayKit
import LinkKit
import SystemConfiguration

import func Carbon.IsSecureEventInputEnabled

@MainActor
final class LinkModel: ObservableObject {
  enum State { case idle, inviting, connecting, receiving, linked, controlling }
  @Published private(set) var state = State.idle
  @Published private(set) var pausedAll = false
  @Published var host = ""
  @Published var service = ""
  @Published var code = ""
  @Published var edge = Edge.full
  @Published var allowInput = false
  @Published private(set) var invitationInterval: ClosedRange<Date>?
  @Published private(set) var invitationError: String?
  @Published var receiver = false {
    didSet {
      guard oldValue != receiver else { return }
      code = ""
      invitationError = nil
      allowInput = false
    }
  }
  @Published var adding: Bool
  @Published var selected: UUID?
  @Published var targetMac: UUID?
  @Published private(set) var controllingID: UUID?
  @Published private(set) var receivingID: UUID?
  @Published var notice = ""
  @Published private(set) var discoveryState: LinkDiscovery.State?
  var nearby: [String] { discoveryState?.invitations ?? [] }
  @Published private(set) var peers: [TrustedPeer]
  @Published private(set) var online = Set<UUID>()
  @Published private(set) var directWiFi = Set<UUID>()
  @Published private(set) var reverseInput: Set<UUID> = []
  @Published private(set) var availableInput = Set<UUID>()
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
  var media: (MediaAdjustment, Bool, Bool) -> Bool = { _, _, _ in false }
  var recordingShortcut: () -> Bool = { false }
  let headless: HeadlessAccess
  private let secureInput: () -> Bool
  private let secureApp: @MainActor () -> SecureInputApp.Report?
  private var attribution = SecureInputApp.Attribution()
  private var inputRequests = Set<UUID>()
  @Published private(set) var localSecureApp: String?
  @Published private(set) var remoteSecureApps = [UUID: String]()
  @Published private(set) var sharingSecureApp = Set<UUID>()
  private let inputRoutes: InputRoutes
  private let defaults: UserDefaults
  private let store: TrustStore
  private let connections: Connections
  private let discovery: LinkDiscovery
  private var pairing: Pairing?
  private var browsing = false
  private var started = false
  private var desktopReady: @MainActor () -> Bool = { false }
  private var desktopCheck: Task<Void, Never>?
  private static let waitingForDesktop = Notification.Name("app.vezham.panel.link.waitForDesktop")
  private var suspensions = Set<Notification.Name>()
  private var observers: [NSObjectProtocol] = []
  private var timer: Task<Void, Never>?
  private var lastLevels = [UUID: [RemoteLevels]]()
  private var acknowledge = Set<UUID>()
  private var advertised = [UUID: Message]()
  private let relay = InputRelay()
  @Published private(set) var inputFailure: InputRelay.Failure?
  var inputBlocked: Bool { inputFailure != nil }
  @Published private(set) var secureInputActive = false
  @Published private(set) var secureInputPeers = Set<UUID>()
  private var cleaningScreen = false
  func setCleaningScreen(_ active: Bool) {
    guard active != cleaningScreen else { return }
    cleaningScreen = active
    configureInput()
  }

  private var readyForInput: Bool {
    started && accessible && !cleaningScreen && !inputBlocked && pairing == nil
      && suspensions.isEmpty
      && !recordingShortcut()
  }

  init(
    defaults: UserDefaults = .standard, storage: TrustStore? = nil, pool: Connections? = nil,
    discovery: LinkDiscovery = LinkDiscovery(),
    secureInput: @escaping () -> Bool = { IsSecureEventInputEnabled() },
    secureApp: @escaping @MainActor () -> SecureInputApp.Report? = SecureInputApp.reportedApp
  ) {
    self.defaults = defaults
    self.discovery = discovery
    headless = HeadlessAccess(defaults: defaults)
    self.secureInput = secureInput
    self.secureApp = secureApp
    inputRoutes = InputRoutes(defaults: defaults)
    pausedAll = defaults.bool(forKey: "panel.link.pausedAll")
    let store = storage ?? TrustStore(defaults: defaults)
    self.store = store
    connections = pool ?? Connections(store: store)
    let configured = inputRoutes.load(store.peers)
    peers = configured.peers
    selected = store.peers.first?.id
    adding = store.peers.isEmpty
    reverseInput = configured.reverse
    edge = Routes.suggestion(configured.peers, reverse: configured.reverse)
    directWiFi = Set(store.peers.map(\.id).filter { defaults.bool(forKey: Self.directKey($0)) })
    sharingSecureApp = Set(peers.map(\.id).filter { defaults.bool(forKey: Self.shareAppKey($0)) })
    connections.prefersDirectWiFi = { [weak self] id in self?.directWiFi.contains(id) == true }
    connections.status = { [weak self] in self?.status($0, connected: $1) }
    connections.message = { [weak self] in self?.receive($1, from: $0) }
    headless.sendDetails = { [weak self] id, details in
      guard let self, started, suspensions.isEmpty, online.contains(id),
        peers.contains(where: { $0.id == id && $0.enabled })
      else { return }
      connections.send(
        .headlessSetup(host: details.host, user: details.user, publicKey: details.key), to: id)
    }
    connections.problem = { [weak self] id, reason in
      guard let self, let peer = self.peers.first(where: { $0.id == id }) else { return }
      self.notice = "\(peer.name) — \(reason)"
    }
    discovery.changed = { [weak self] state in
      guard let self else { return }
      discoveryState = state
      if !service.isEmpty && !nearby.contains(service) { service = "" }
    }
    relay.send = { [weak self] in self?.connections.send($1, to: $0) }
    relay.secureInput = { [weak self] in
      guard let self else { return true }
      let secure = self.secureInput()
      if !self.online.isEmpty && secure != self.secureInputActive {
        self.updateKeyboard(secure)
      }
      return secure
    }
    relay.pauseAll = { [weak self] in self?.setPausedAll(true) }
    relay.edgeDrop.share = { [weak self] in self?.shares[$0] }
    relay.edgeDrop.review = { [weak self] id in self?.reviewTransfer(id) }
    relay.changed = { [weak self] in self?.updateState() }
    relay.media = { [weak self] in self?.media($0, $1, $2) ?? false }
    relay.canMirror = { [weak self] in self?.canMirror() ?? false }
    relay.mirror = { [weak self] in self?.mirror() }
    relay.interrupted = { [weak self] failure in
      guard let self else { return }
      inputFailure = failure
      mediaKeys = false
      relay.stop()
      updateKeyboard(secureInputActive, name: localSecureApp)
    }
  }

  static func desktopAvailable(_ session: [String: Any]?, loginWindowActive: Bool) -> Bool {
    guard let session, session[kCGSessionOnConsoleKey as String] as? Bool == true,
      session[kCGSessionLoginDoneKey as String] as? Bool == true, !loginWindowActive
    else { return false }
    // vx-bot/NOTE: An unlocked session can omit this field entirely.
    guard let lock = session["CGSSessionScreenIsLocked"] else { return true }
    return lock as? Bool == false
  }

  private static func currentDesktopAvailable() -> Bool {
    desktopAvailable(
      CGSessionCopyCurrentDictionary() as? [String: Any],
      loginWindowActive: NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        == "com.apple.loginwindow")
  }

  func start(desktopReady: @escaping @MainActor () -> Bool = LinkModel.currentDesktopAvailable) {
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
    observers.append(
      workspace.addObserver(
        forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
      ) { [weak self] note in
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
          app.bundleIdentifier == "com.apple.loginwindow"
        else { return }
        MainActor.assumeIsolated { _ = self?.checkDesktop() }
      })
    self.desktopReady = desktopReady
    checkDesktop()
    if pausedAll { suspensions.insert(Self.userPause) }
    if suspensions.isEmpty { connections.resume() }
    updateState()
  }

  // vx-bot/NOTE: A lock can predate launch, and a wake or unlock notification
  // can arrive before the login window yields the console to the desktop.
  @discardableResult
  private func checkDesktop() -> Bool {
    guard started, !suspensions.contains(Self.waitingForDesktop) else { return false }
    if desktopReady() { return true }
    // vx-bot/NOTE: The login window may replace an already connected desktop
    // without a lock notification. Retire input and pending shares together.
    session(Self.waitingForDesktop, paused: true)
    desktopCheck = Task { [weak self] in
      while !Task.isCancelled {
        do { try await Task.sleep(for: .seconds(1)) } catch { return }
        guard let self, self.started, !Task.isCancelled else { return }
        guard self.desktopReady() else { continue }
        self.desktopCheck = nil
        self.session(Self.waitingForDesktop, paused: false)
        return
      }
    }
    return false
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
      relay.stop()
      connections.suspend()
    } else if suspensions.remove(reason) != nil && suspensions.isEmpty && started {
      if reason != Self.waitingForDesktop { checkDesktop() }
      if suspensions.isEmpty {
        connections.resume()
        discover(browsing)
      }
    }
    configureInput()
    updateState()
  }

  func shutdown() {
    started = false
    desktopReady = { false }
    desktopCheck?.cancel()
    desktopCheck = nil
    suspensions.remove(Self.waitingForDesktop)
    headless.update(peers: [], online: [], active: false)
    timer?.cancel()
    pairing?.cancel()
    discovery.stop()
    connections.suspend()
    relay.stop()
  }

  var localHost: String {
    if let name = SCDynamicStoreCopyLocalHostName(nil) as String? { return name + ".local" }
    return ProcessInfo.processInfo.hostName
  }

  func discover(_ visible: Bool) {
    browsing = visible
    guard visible && started && suspensions.isEmpty && pairing == nil && !receiver else {
      discovery.stop()
      discoveryState = nil
      return
    }
    discovery.start()
  }

  func retryDiscovery() {
    guard browsing, adding, started, suspensions.isEmpty, pairing == nil, !receiver else { return }
    discovery.stop()
    discovery.start()
  }

  func setMedia(_ enabled: Bool) {
    accessible = AXIsProcessTrusted()
    if enabled && !accessible {
      notice = "Enable Panel in Privacy & Security → Accessibility, then retry."
      return
    }
    inputFailure = nil
    mediaKeys = enabled
    notice = ""
    configureInput()
    if mediaKeys == enabled { defaults.set(enabled, forKey: "panel.mediaKeys") }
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
    let useInput = receiving == receiver && allowInput
    let route = edge
    exchange.onSave = { [weak self] id, name, secret in
      guard let self else { throw CancellationError() }
      let peer = TrustedPeer(
        id: id, name: name, receiving: receiving, enabled: false)
      try store.save(peer, secret: secret)
    }
    exchange.onRollback = { [weak self] id in
      guard let self else { return }
      inputRoutes.remove(id)
      do { try store.forget(id) } catch { notice = error.localizedDescription }
      reload()
    }
    exchange.onCommit = { [weak self] id in
      guard let self, var peer = store.peers.first(where: { $0.id == id }) else { return }
      peer.enabled = true
      store.update(peer)
      peer.edge = route
      peer.input = useInput
      if let plan = Routes.reassigning(peer, among: peers, reverse: reverseInput) {
        inputRoutes.store(plan + [peer], reverse: reverseInput)
      } else {
        peer.input = false
        inputRoutes.store([peer], reverse: reverseInput)
        notice = "That edge is in use. Choose a free edge to enable input."
      }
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
    configureInput()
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
    // vx-bot/NOTE: Keep the chosen access visible for a manual retry. Never issue a new key in the background.
    receiver = invitationError != nil
    self.invitationError = invitationError
    if !receiver { allowInput = false }
    adding = receiver || peers.isEmpty
    if adding { discover(browsing) }
    configureInput()
    updateState()
  }

  private func reload() {
    let configured = inputRoutes.load(store.peers)
    peers = configured.peers
    reverseInput = configured.reverse
    edge = Routes.suggestion(peers, reverse: reverseInput)
    for peer in peers where !peer.sendsInput(reverseInput) && !peer.acceptsInput(reverseInput) {
      if sharingSecureApp.contains(peer.id) {
        sharingSecureApp.remove(peer.id)
        defaults.removeObject(forKey: Self.shareAppKey(peer.id))
      }
    }
    if !peers.contains(where: { $0.id == selected }) { selected = peers.first?.id }
    adding = peers.isEmpty
    connections.refresh()
    configureInput()
    updateState()
  }

  private static func shareAppKey(_ id: UUID) -> String {
    "panel.link.shareSecureInputApp." + id.uuidString
  }

  func setShareSecureApp(_ id: UUID, enabled: Bool) {
    guard sharingSecureApp.contains(id) != enabled else { return }
    if enabled {
      guard let peer = peers.first(where: { $0.id == id }), peer.enabled,
        peer.acceptsInput(reverseInput) || peer.sendsInput(reverseInput)
      else { return }
      sharingSecureApp.insert(id)
      defaults.set(true, forKey: Self.shareAppKey(id))
    } else {
      sharingSecureApp.remove(id)
      defaults.removeObject(forKey: Self.shareAppKey(id))
    }
    configureInput()
  }

  private static func directKey(_ id: UUID) -> String {
    "panel.link.directWiFi." + id.uuidString
  }

  func transport(for peer: TrustedPeer) -> LinkTransport {
    connections.transport(for: peer.id)
  }

  func setDirectWiFi(_ peer: TrustedPeer, enabled: Bool) {
    let id = peer.id
    guard peers.contains(where: { $0.id == id && $0.enabled }),
      directWiFi.contains(id) != enabled
    else { return }
    guard shares[id]?.ready != false, controllingID != id, receivingID != id else {
      notice = "Finish sharing or return the pointer before changing the connection."
      return
    }
    if enabled {
      directWiFi.insert(id)
      defaults.set(true, forKey: Self.directKey(id))
    } else {
      directWiFi.remove(id)
      defaults.removeObject(forKey: Self.directKey(id))
    }
    notice = ""
    connections.reconnect(id)
  }

  func setEnabled(_ peer: TrustedPeer, _ enabled: Bool) {
    update(peer) { $0.enabled = enabled }
  }

  func setInput(_ peer: TrustedPeer, _ value: Bool) {
    update(peer) { latest in
      if value && !latest.receiving && !inputRoutes.hasRoute(for: latest.id) {
        latest.edge = Routes.suggestion(peers, reverse: reverseInput)
      }
      latest.input = value
    }
  }

  func setReverseInput(_ peer: TrustedPeer, _ enabled: Bool) {
    guard var latest = peers.first(where: { $0.id == peer.id }), latest.enabled else { return }
    if enabled && latest.receiving && !inputRoutes.hasRoute(for: latest.id) {
      latest.edge = Routes.suggestion(peers, reverse: reverseInput)
    }
    var proposed = reverseInput
    if enabled { proposed.insert(latest.id) } else { proposed.remove(latest.id) }
    guard let changes = Routes.reassigning(latest, among: peers, reverse: proposed) else {
      notice = "That edge is in use. Choose another edge first."
      return
    }
    inputRoutes.store(changes + [latest], reverse: proposed)
    inputFailure = nil
    notice = ""
    reload()
  }

  func setEdge(_ peer: TrustedPeer, _ edge: Edge) {
    update(peer) { $0.edge = edge }
  }

  private func update(_ peer: TrustedPeer, change: (inout TrustedPeer) -> Void) {
    guard var latest = peers.first(where: { $0.id == peer.id }) else { return }
    change(&latest)
    guard let changes = Routes.reassigning(latest, among: peers, reverse: reverseInput) else {
      notice = "That edge is in use. Pick a free edge or pause another Mac."
      return
    }
    inputFailure = nil
    notice = ""
    inputRoutes.store(changes + [latest], reverse: reverseInput)
    if var metadata = store.peers.first(where: { $0.id == latest.id }),
      metadata.enabled != latest.enabled
    {
      metadata.enabled = latest.enabled
      store.update(metadata)
    }
    reload()
  }

  func forget(_ peer: TrustedPeer) {
    notice = ""
    inputRoutes.remove(peer.id)
    setShareSecureApp(peer.id, enabled: false)
    directWiFi.remove(peer.id)
    defaults.removeObject(forKey: Self.directKey(peer.id))
    do {
      try headless.remove(peer.id)
      try store.forget(peer.id)
    } catch { notice = error.localizedDescription }
    reload()
  }

  func retryInput() {
    inputFailure = nil
    notice = ""
    configureInput()
  }

  func retry(_ peer: TrustedPeer) {
    inputFailure = nil
    notice = ""
    connections.reconnect(peer.id)
  }

  private func updateState() {
    headless.update(
      peers: peers, online: online, active: started && suspensions.isEmpty && !pausedAll)
    if controllingID != relay.controlling?.id { controllingID = relay.controlling?.id }
    if receivingID != relay.receiving { receivingID = relay.receiving }
    let next: State
    if relay.controlling != nil {
      next = .controlling
    } else if pairing != nil {
      return
    } else if !started || !suspensions.isEmpty {
      next = .idle
    } else if peers.contains(where: { $0.enabled && (!$0.receiving || $0.sendsInput(reverseInput)) }
    ) {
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
        checkDesktop(), online.insert(id).inserted
      else { return }
      shares[id] = LinkShare(
        peer: peer.name,
        allowed: { [weak self] in
          guard let self else { return false }
          return self.started && self.suspensions.isEmpty && self.online.contains(id)
            && !self.secureInput() && self.desktopReady()
        },
        send: { [weak self] in self?.connections.send(.transfer($0), to: id) },
        attention: { [weak self] needed in
          if needed { self?.attention.insert(id) } else { self?.attention.remove(id) }
        })
      shares[id]?.showReview = { [weak self] in self?.reviewTransfer(id) }
      notice = ""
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
      availableInput.remove(id)
      secureInputPeers.remove(id)
      inputRequests.remove(id)
      remoteSecureApps[id] = nil
      remote[id] = nil
      advertised[id] = nil
      lastLevels[id] = nil
      acknowledge.remove(id)
      relay.drop(id)
    }
    configureInput()
    publishLevels()
    updateState()
  }

  private func poll() {
    timer = Task { [weak self] in
      var tick = 0
      while !Task.isCancelled {
        do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
        guard let self, !Task.isCancelled, self.checkDesktop() else { return }
        tick += 1
        configureInput()
        if tick % 4 == 0 {
          for share in shares.values { share.expire() }
        }
        if tick % 4 == 0 || !acknowledge.isEmpty { publishLevels() }
      }
    }
  }

  func publishLevels() {
    let receivers = peers.filter { $0.receiving && online.contains($0.id) }
    guard !receivers.isEmpty, suspensions.isEmpty else { return }
    let current = levels()
    for peer in receivers where acknowledge.remove(peer.id) != nil || lastLevels[peer.id] != current
    {
      lastLevels[peer.id] = current
      connections.send(.levels(current), to: peer.id)
    }
  }

  private func configureInput() {
    let trusted = AXIsProcessTrusted()
    if trusted != accessible { accessible = trusted }
    let localKeys =
      started && mediaKeys && trusted && !cleaningScreen && !inputBlocked
      && suspensions.allSatisfy { $0 == Self.userPause }
    let live = peers.filter { $0.enabled && online.contains($0.id) }
    let eligible = readyForInput ? live : []
    let routes = eligible.filter { $0.sendsInput(reverseInput) && availableInput.contains($0.id) }
    let hosts = Set(eligible.filter { $0.acceptsInput(reverseInput) }.map(\.id))
    relay.configure(routes: routes, hosts: hosts, mediaKeys: localKeys)
    let secure = !live.isEmpty && secureInput()
    // vx-bot/NOTE: Resolve the app on the existing poll, never in the input event tap.
    let lookup =
      secure && live.contains { $0.acceptsInput(reverseInput) || $0.sendsInput(reverseInput) }
    let report = lookup && !attribution.ambiguous ? secureApp() : nil
    updateKeyboard(secure, name: attribution.name(for: report))
    relay.refreshPreview(requests: inputRequests, localSecure: secure)
  }

  private func updateKeyboard(_ secure: Bool, name: String? = nil) {
    if !secure { attribution = .init() }
    if secureInputActive != secure { secureInputActive = secure }
    if localSecureApp != name { localSecureApp = name }
    relay.updateKeyboard(localSecure: secure, securePeers: secureInputPeers)
    let ready = readyForInput
    for peer in peers where peer.enabled && online.contains(peer.id) {
      let accepts = ready && peer.acceptsInput(reverseInput)
      let requests = ready && peer.sendsInput(reverseInput)
      let access = SecureInputApp.access(
        accepts: accepts, requests: requests, peerAccepts: availableInput.contains(peer.id),
        peerRequests: inputRequests.contains(peer.id), secure: secure,
        sharing: sharingSecureApp.contains(peer.id), appName: name)
      if remoteSecureApps[peer.id] != nil && !hasAppRoute(peer) {
        remoteSecureApps[peer.id] = nil
      }
      if advertised[peer.id] != access {
        advertised[peer.id] = access
        connections.send(access, to: peer.id)
      }
    }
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

  private func hasAppRoute(_ peer: TrustedPeer) -> Bool {
    (peer.sendsInput(reverseInput) && availableInput.contains(peer.id))
      || (peer.acceptsInput(reverseInput) && inputRequests.contains(peer.id))
  }

  private func receive(_ message: Message, from id: UUID) {
    guard started, suspensions.isEmpty, online.contains(id),
      let peer = peers.first(where: { $0.id == id && $0.enabled })
    else { return }
    // vx-bot/NOTE: Recheck before accepting actions between polls. Keep
    // synchronous session queries out of continuous motion and scrolling.
    switch message {
    case .enter, .button, .key, .media, .adjust, .headlessSetup, .transfer(.offer):
      guard checkDesktop() else { return }
    default: break
    }
    switch message {
    case .headlessSetup(let host, let user, let publicKey):
      guard let details = HeadlessIdentity(host: host, user: user, key: publicKey) else { return }
      headless.receive(details, from: id)
    case .transfer(let wire):
      shares[id]?.receive(wire)
    case .inputAllowed(let permitted, let pause, let request, let appName):
      if request == true { inputRequests.insert(id) } else { inputRequests.remove(id) }
      if pause == .secureInput { secureInputPeers.insert(id) } else { secureInputPeers.remove(id) }
      if permitted { availableInput.insert(id) } else { availableInput.remove(id) }
      remoteSecureApps[id] =
        pause == .secureInput && hasAppRoute(peer) ? SecureInputApp.validated(appName) : nil
      configureInput()
    case .leave(let fraction):
      if relay.receiving == id {
        relay.receive(message, from: id)
      } else if (0...1).contains(fraction) {
        relay.returnHome(id, at: fraction)
      }
    case .levels(let values):
      guard !peer.receiving, RemoteLevels.valid(values) else { return }
      remote[id] = values
    case .adjust(let target, let raw, let value):
      guard !cleaningScreen, peer.receiving, let key = Control(rawValue: raw),
        (0...1).contains(value),
        key != .mute || value == 0 || value == 1,
        lastLevels[id]?.contains(where: { $0.id == target && $0.supports(key) }) == true
      else { return }
      adjust(target, key, value)
      acknowledge.insert(id)
    case .enter, .move, .button, .scroll, .gesture, .key, .media:
      guard peer.acceptsInput(reverseInput), readyForInput else {
        if case .enter = message { connections.send(.leave(0.5), to: id) }
        configureInput()
        return
      }
      relay.receive(message, from: id, previewRequests: inputRequests)
    default: break
    }
  }
}
