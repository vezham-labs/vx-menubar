import AppKit
import LinkKit
import LocalAuthentication
import OSLog
import SwiftUI

@MainActor
final class HeadlessAccess: ObservableObject {
  private static let logger = Logger(subsystem: "app.vezham.panel", category: "Headless")
  private static let sharingApp = URL(
    fileURLWithPath: "/System/Applications/Utilities/Screen Sharing.app")
  private static let storageKey = "panel.link.headless"
  private let defaults: UserDefaults
  @Published private(set) var saved: [UUID: HeadlessMac]
  @Published private(set) var messages = [UUID: String]()
  @Published private(set) var busy = Set<UUID>()
  private var enabled = Set<UUID>()
  @Published private(set) var online = Set<UUID>()
  @Published private(set) var offers = [UUID: HeadlessIdentity]()
  @Published private(set) var unverifiedSharing = Set<UUID>()
  @Published private(set) var recovery = Set<UUID>()
  var sendDetails: (UUID, HeadlessIdentity) -> Void = { _, _ in }
  private var offerTimers = [UUID: Task<Void, Never>]()
  private var network: HeadlessNetwork?
  private var connected = true
  private var jobs = [UUID: Task<Void, Never>]()
  private var pendingChecks = Set<UUID>()
  private var discovery = [UUID: HeadlessDiscovery]()
  private var dismissed = Set<UUID>()
  private var approvals = [UUID: UnlockApproval]()
  private var settings: NSWindow?

  init(defaults: UserDefaults) {
    self.defaults = defaults
    saved =
      defaults.data(forKey: Self.storageKey).flatMap {
        try? JSONDecoder().decode([UUID: HeadlessMac].self, from: $0)
      } ?? [:]
  }

  func closeSettings() {
    settings?.close()
    settings = nil
  }

  func configure(_ peer: TrustedPeer, once: Bool = false) {
    guard enabled.contains(peer.id) else { return }
    if once {
      guard recovery.contains(peer.id) else { return }
      if busy.contains(peer.id) {
        // The user chose manual recovery. Stop the desktop wait before opening the form.
        cancel(peer.id)
        recovery.insert(peer.id)
      }
    }
    let view = HeadlessSetup(access: self, peer: peer, once: once)
    let window = NSWindow(contentViewController: NSHostingController(rootView: view))
    window.title = "Headless Access · \(peer.name)"
    window.styleMask = [.titled, .closable]
    window.isReleasedWhenClosed = false
    settings?.close()
    settings = window
    window.center()
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
  }

  func share(_ details: HeadlessIdentity, with id: UUID) -> Bool {
    guard enabled.contains(id), online.contains(id), HeadlessIdentity.local() == details else {
      return false
    }
    sendDetails(id, details)
    return true
  }

  func receive(_ details: HeadlessIdentity, from id: UUID, lifetime: Duration = .seconds(300)) {
    guard enabled.contains(id), online.contains(id), saved[id] == nil else { return }
    discardOffer(id)
    offers[id] = details
    offerTimers[id] = Task { [weak self] in
      do { try await Task.sleep(for: lifetime) } catch { return }
      if !Task.isCancelled { self?.discardOffer(id) }
    }
  }

  private func discardOffer(_ id: UUID) {
    offerTimers.removeValue(forKey: id)?.cancel()
    if offers[id] != nil { offers[id] = nil }
  }

  func save(
    id: UUID, confirmed: HeadlessIdentity?, password: Data, automatic: Bool, mode: ScreenSharingMode
  ) async throws {
    guard enabled.contains(id), !busy.contains(id) else { throw CancellationError() }
    try LoginVault.validate(password)
    let previous = saved[id]
    var mac: HeadlessMac
    if let previous, previous.id == id, confirmed == nil {
      mac = previous
      mac.automatic = automatic
      mac.preferredSharingMode = mode
    } else {
      guard previous == nil, let confirmed, offers[id] == confirmed, online.contains(id) else {
        throw HeadlessError.identity
      }
      mac = HeadlessMac(
        id: id, host: confirmed.host, user: confirmed.user,
        fingerprint: confirmed.fingerprint, automatic: automatic,
        preferredSharingMode: mode, publicHostKey: confirmed.key)
    }
    let probe = try await LoginSSH.check(mac)
    try Task.checkCancellation()
    if previous == nil {
      guard !probe.locked else { throw HeadlessError.unavailable }
      let routes = await SharingService.routes(mac.host)
      var verified = false
      for route in routes {
        do {
          let response = try await LoginSSH.check(mac, route: route)
          if !response.locked {
            verified = true
            break
          }
        } catch HeadlessError.unavailable { continue }
      }
      guard verified else { throw HeadlessError.sharing }
    }
    try Task.checkCancellation()
    guard enabled.contains(id), saved[id] == previous, !busy.contains(id),
      confirmed == offers[id]
    else { throw CancellationError() }
    try LoginVault.save(password, for: mac)
    cancel(id)
    discardOffer(id)
    saved[id] = mac
    observe(id)
    persist()
    messages[id] = "Ready for \(mac.host)"
    if automatic && probe.locked { connect(id) }
  }

  private func persist() {
    defaults.set(try? JSONEncoder().encode(saved), forKey: Self.storageKey)
  }

  func setSharingMode(_ id: UUID, _ mode: ScreenSharingMode) {
    guard let mac = saved[id], !busy.contains(id), mac.sharingMode != mode else { return }
    saved[id]?.preferredSharingMode = mode
    persist()
  }

  func setAutomatic(_ id: UUID, _ value: Bool) {
    guard saved[id] != nil else { return }
    saved[id]?.automatic = value
    persist()
    observe(id)
    if value && !online.contains(id) { watch(id) }
    if !value { cancel(id) }
  }

  func remove(_ id: UUID) throws {
    guard saved[id] != nil else { return }
    cancel(id)
    try LoginVault.remove(id)
    saved[id] = nil
    observe(id)
    persist()
  }

  func update(peers: [TrustedPeer], online: Set<UUID>, active: Bool) {
    let current = active ? Set(peers.filter(\.enabled).map(\.id)) : []
    let online = online.intersection(current)
    let reconnected = online.subtracting(self.online)
    let disconnected = self.online.subtracting(online)
    for id in disconnected { discardOffer(id) }
    let started = current.subtracting(enabled)
    for id in enabled.subtracting(current) {
      discovery[id] = nil
      cancel(id)
    }
    if !active { closeSettings() }
    self.enabled = current
    if self.online != online { self.online = online }
    for id in started { observe(id) }
    monitorNetwork()
    for id in current {
      if online.contains(id) {
        // A network loss can cancel the watcher before Link reports the reconnection.
        if reconnected.contains(id), !busy.contains(id), !dismissed.contains(id) {
          cancel(id)
        }
        dismissed.remove(id)
      } else if started.contains(id) || disconnected.contains(id) {
        watch(id)
      }
    }
  }

  private func observe(_ id: UUID) {
    discovery[id] = nil
    dismissed.remove(id)
    defer { monitorNetwork() }
    guard enabled.contains(id), let mac = saved[id], mac.id == id, mac.automatic else { return }
    discovery[id] = HeadlessDiscovery(host: mac.host) { [weak self] in
      guard let self, !online.contains(id) else { return }
      watch(id)
    }
  }

  private func monitorNetwork() {
    if discovery.isEmpty {
      network = nil
      connected = true
    } else if network == nil {
      network = HeadlessNetwork { [weak self] up in self?.networkChanged(up) }
    }
  }

  func networkChanged(_ up: Bool) {
    connected = up
    for id in discovery.keys where !online.contains(id) && !busy.contains(id) {
      if !up {
        pendingChecks.remove(id)
        jobs.removeValue(forKey: id)?.cancel()
      }
      watch(id)
    }
  }

  func cancel(_ id: UUID) {
    pendingChecks.remove(id)
    unverifiedSharing.remove(id)
    recovery.remove(id)
    if busy.contains(id) { dismissed.insert(id) }
    approvals.removeValue(forKey: id)?.invalidate()
    jobs.removeValue(forKey: id)?.cancel()
    busy.remove(id)
    messages[id] = nil
  }

  // vx-bot/NOTE: Only watch a bounded restart window. Sleep, Wi-Fi loss and a
  // normal screen lock must never request a password or open a remote desktop.
  private func watch(_ id: UUID) {
    guard let mac = saved[id], mac.id == id, mac.automatic, enabled.contains(id),
      !busy.contains(id), !dismissed.contains(id)
    else { return }
    unverifiedSharing.remove(id)
    guard connected else {
      messages[id] = "Waiting for the local network…"
      return
    }
    guard jobs[id] == nil else {
      pendingChecks.insert(id)
      return
    }
    messages[id] = nil
    jobs[id] = Task { [weak self] in
      do {
        let login = try await HeadlessStartup.detect(
          consumeAnnouncement: { self?.pendingChecks.remove(id) != nil },
          probe: {
            let login = try await LoginSSH.Login(mac)
            return login.probe.locked ? login : nil
          })
        try Task.checkCancellation()
        if let login {
          Self.logger.notice("Verified FileVault prompt detected")
          self?.connect(id, detected: login)
          return
        }
      } catch {
        guard !Task.isCancelled else { return }
        if let error = error as? HeadlessError, error == .prompt || error == .identity {
          if error == .prompt {
            Self.logger.error("FileVault SSH prompt unavailable")
            self?.recovery.insert(id)
          }
          self?.dismissed.insert(id)
          self?.messages[id] = error.localizedDescription
        } else {
          self?.messages[id] = "Offline. Waiting for this Mac to reappear…"
        }
      }
      self?.pendingChecks.remove(id)
      self?.jobs[id] = nil
    }
  }

  // vx-bot/NOTE: A running desktop may be reachable before Link comes back.
  // This button never starts a FileVault login or reads the saved password.
  func openScreenSharing(_ id: UUID) {
    guard let mac = saved[id], mac.id == id, enabled.contains(id), !busy.contains(id) else {
      return
    }
    let recovering = recovery.contains(id)
    cancel(id)
    if recovering { recovery.insert(id) }
    busy.insert(id)
    messages[id] = "Checking Screen Sharing on \(mac.host)…"
    jobs[id] = Task { [weak self] in
      guard let self, !Task.isCancelled else { return }
      do {
        let routes = await SharingService.routes(mac.host)
        let result = try await HeadlessStartup.checkSharing(
          routes: SharingService.ordered(routes, for: mac), fingerprint: mac.fingerprint,
          probe: { try await LoginSSH.check(mac, route: $0) })
        try Task.checkCancellation()
        switch result {
        case .verified(let route):
          try await openVerifiedDesktop(mac, route: route)
          recovery.remove(id)
        case .offline:
          messages[id] =
            "Screen Sharing isn’t responding. Check Wi-Fi, unlock FileVault if needed and check that Screen Sharing is on."
        case .locked:
          messages[id] = "Unlock FileVault before opening Screen Sharing."
        case .unverified:
          unverifiedSharing.insert(id)
          messages[id] =
            "Screen Sharing responded, but Remote Login couldn’t verify this Mac. Only connect manually if you can confirm its identity."
        }
      } catch {
        guard !Task.isCancelled else { return }
        if error as? HeadlessError == .identity {
          dismissed.insert(id)
          recovery.remove(id)
        }
        messages[id] =
          (error as? HeadlessError)?.localizedDescription ?? "Couldn’t open Screen Sharing."
      }
      busy.remove(id)
      jobs[id] = nil
    }
  }

  func openSharingApp(_ id: UUID) {
    guard enabled.contains(id), unverifiedSharing.contains(id), !busy.contains(id) else { return }
    // vx-bot/NOTE: Never pass a destination or account without a verified host key.
    if !NSWorkspace.shared.open(Self.sharingApp) {
      messages[id] = "Couldn’t open the Screen Sharing app."
    }
  }

  private func openVerifiedDesktop(_ mac: HeadlessMac, route: SharingRoute) async throws {
    let id = mac.id
    guard let url = route.url(for: mac) else { throw HeadlessError.address }
    if case .ipv6 = route {
      Self.logger.notice("Screen Sharing verified on IPv6")
    } else {
      Self.logger.notice("Screen Sharing verified on IPv4")
    }
    _ = try await NSWorkspace.shared.open(
      [url], withApplicationAt: Self.sharingApp, configuration: NSWorkspace.OpenConfiguration())
    Self.logger.notice("Opened native Screen Sharing")
    try Task.checkCancellation()
    if let current = saved[id], current.binding == mac.binding {
      let host = route.sharingHost(for: mac)
      if current.lastSharingHost != host {
        saved[id]?.lastSharingHost = host
        persist()
        messages[id] = "If Screen Sharing asks, choose Remember password for this address."
      } else {
        messages[id] = "Screen Sharing opened"
      }
    }
  }

  func connect(_ id: UUID) {
    connect(id, detected: nil)
  }

  func signInOnce(_ id: UUID, password: Data) {
    guard recovery.contains(id) else { return }
    connect(id, detected: nil, manual: password)
  }

  private func connect(_ id: UUID, detected: LoginSSH.Login?, manual: Data? = nil) {
    guard let mac = saved[id], mac.id == id, enabled.contains(id), !busy.contains(id) else {
      return
    }
    let retry = recovery.contains(id) && detected == nil && manual == nil
    cancel(id)
    busy.insert(id)
    jobs[id] = Task { [weak self] in
      guard let self else { return }
      do {
        messages[id] = "Checking \(mac.host)…"
        let login: LoginSSH.Login?
        let state: LoginProbe
        if let manual {
          login = nil
          state = try await LoginSSH.signInOnce(mac, password: manual)
        } else {
          let session: LoginSSH.Login
          if let detected { session = detected } else { session = try await LoginSSH.Login(mac) }
          login = session
          state = session.probe
        }
        let route = try await HeadlessStartup.waitForDesktop(
          detected: state, fingerprint: mac.fingerprint,
          probe: { try await LoginSSH.check(mac, route: $0) },
          unlock: {
            if let login { try await self.unlock(mac, login: login) }
          },
          ready: {
            if !self.recovery.contains(id) { self.messages[id] = "Waiting for Screen Sharing…" }
            let routes = await SharingService.routes(mac.host)
            return SharingService.ordered(routes, for: mac)
          },
          onUnconfirmed: {
            guard retry else { return }
            self.recovery.insert(id)
            self.messages[id] =
              "No new FileVault prompt. Waiting for Screen Sharing. You can sign in once now."
          })
        try Task.checkCancellation()
        recovery.remove(id)
        try await openVerifiedDesktop(mac, route: route)
      } catch {
        if !Task.isCancelled {
          Self.logger.error("Headless connection stopped")
          let failure = error as? HeadlessError
          if failure != .unavailable { dismissed.insert(id) }
          recovery.remove(id)
          if let failure, failure.canSignInOnce { recovery.insert(id) }
          messages[id] =
            (error as? HeadlessError)?.localizedDescription ?? "Connection interrupted. Try again."
        }
      }
      guard !Task.isCancelled else { return }
      busy.remove(id)
      jobs[id] = nil
    }
  }

  private func unlock(_ mac: HeadlessMac, login: LoginSSH.Login) async throws {
    guard login.remaining > .zero else { throw HeadlessError.prompt }
    let context = UnlockApproval(mac)
    approvals[mac.id] = context
    let timer = Task {
      do { try await Task.sleep(for: login.remaining) } catch { return }
      if !Task.isCancelled { context.invalidate() }
    }
    defer {
      timer.cancel()
      context.invalidate()
      if approvals[mac.id] === context { approvals[mac.id] = nil }
    }
    messages[mac.id] = "Approve on this Mac…"
    var password: Data
    do {
      password = try await Task.detached(priority: .userInitiated) {
        try context.readPassword()
      }.value
    } catch {
      if login.remaining <= .zero { throw HeadlessError.prompt }
      throw error
    }
    defer { password.resetBytes(in: password.indices) }
    try Task.checkCancellation()
    Self.logger.notice("Local approval completed")
    messages[mac.id] = "Unlocking FileVault…"
    try await login.respond(password)
    Self.logger.notice("FileVault response handed to SSH")
    try Task.checkCancellation()
  }
}

@MainActor
enum HeadlessStartup {
  static func detect<Challenge>(
    consumeAnnouncement: () -> Bool, probe: () async throws -> Challenge?,
    now: () -> ContinuousClock.Instant = { .now },
    sleep: (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
  ) async throws -> Challenge? {
    let deadline = now().advanced(by: .seconds(120))
    var normalReplies = 0
    while true {
      try Task.checkCancellation()
      let remaining = now().duration(to: deadline)
      if remaining > .zero { try await sleep(min(.seconds(4), remaining)) }
      try Task.checkCancellation()
      // vx-bot/NOTE: A late address may arrive during the last sleep or probe.
      // Each regular probe consumes all earlier signals. Allow only one final check.
      let pending = consumeAnnouncement()
      let final = now() >= deadline
      guard !final || pending else { break }
      do {
        let challenge = try await probe()
        try Task.checkCancellation()
        if let challenge { return challenge }
        normalReplies += 1
        if normalReplies == 2 { return nil }
      } catch HeadlessError.prompt {
        throw HeadlessError.prompt
      } catch HeadlessError.identity {
        throw HeadlessError.identity
      } catch {
        try Task.checkCancellation()
      }
      if final { break }
    }
    guard normalReplies > 0 else { throw HeadlessError.unavailable }
    return nil
  }

  enum SharingCheck: Equatable {
    case verified(SharingRoute)
    case offline, locked, unverified
  }

  static func checkSharing(
    routes: [SharingRoute], fingerprint: String,
    probe: (SharingRoute) async throws -> LoginProbe, expired: () -> Bool = { false }
  ) async throws -> SharingCheck {
    try Task.checkCancellation()
    var result: SharingCheck = routes.isEmpty ? .offline : .unverified
    for route in routes {
      if expired() { break }
      do {
        let state = try await probe(route)
        try Task.checkCancellation()
        guard state.fingerprint == fingerprint else { throw HeadlessError.identity }
        if !state.locked { return .verified(route) }
        result = .locked
      } catch HeadlessError.unavailable {
        try Task.checkCancellation()
      }
    }
    return result
  }

  @discardableResult
  static func waitForDesktop(
    detected initial: LoginProbe, fingerprint: String,
    probe: (SharingRoute) async throws -> LoginProbe, unlock: () async throws -> Void,
    ready: () async -> [SharingRoute],
    onUnconfirmed: () -> Void = {},
    now: () -> ContinuousClock.Instant = { .now },
    sleep: (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
  ) async throws -> SharingRoute {
    try Task.checkCancellation()
    guard initial.fingerprint == fingerprint else { throw HeadlessError.identity }
    if initial.locked {
      do {
        try await unlock()
      } catch HeadlessError.unavailable {
        // A different client can finish unlocking while approval is pending.
        // Never retry the password. Wait for the verified desktop instead.
      }
    }

    let deadline = now().advanced(by: .seconds(120))
    var awaitingFirstCheck = !initial.locked
    while now() < deadline {
      try Task.checkCancellation()
      let result = try await checkSharing(
        routes: await ready(), fingerprint: fingerprint, probe: probe,
        expired: { now() >= deadline })
      if case .verified(let route) = result, now() < deadline { return route }
      try Task.checkCancellation()
      // Some Macs show the FileVault banner only on the first SSH connection.
      // Offer manual recovery while keeping the full desktop startup window.
      if awaitingFirstCheck {
        awaitingFirstCheck = false
        onUnconfirmed()
      }
      let remaining = now().duration(to: deadline)
      if remaining > .zero { try await sleep(min(.seconds(2), remaining)) }
    }
    try Task.checkCancellation()
    throw initial.locked ? HeadlessError.timeout : HeadlessError.sharing
  }
}

// vx-bot/NOTE: The worker owns one immutable request. On the main actor the only
// permitted operation is LAContext.invalidate(), which cancels a pending prompt.
private final class UnlockApproval: @unchecked Sendable {
  private let context = LAContext()
  private let mac: HeadlessMac

  init(_ mac: HeadlessMac) {
    self.mac = mac
    context.localizedReason = "Unlock FileVault on \(mac.user)@\(mac.host)"
    context.localizedFallbackTitle = "Use Password"
  }

  func invalidate() { context.invalidate() }
  func readPassword() throws -> Data { try LoginVault.unlock(mac, context: context) }
}
