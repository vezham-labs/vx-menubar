import AppKit
import LinkKit
import LocalAuthentication
import OSLog
import SwiftUI

@MainActor
final class HeadlessAccess: ObservableObject {
  private static let logger = Logger(subsystem: "app.vezham.panel", category: "Headless")
  private static let storageKey = "panel.link.headless"
  private let defaults: UserDefaults
  @Published private(set) var saved: [UUID: HeadlessMac]
  @Published private(set) var messages = [UUID: String]()
  @Published private(set) var busy = Set<UUID>()
  private var enabled = Set<UUID>()
  private var online = Set<UUID>()
  private var jobs = [UUID: Task<Void, Never>]()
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

  func configure(_ peer: TrustedPeer) {
    guard enabled.contains(peer.id) else { return }
    let view = HeadlessSetup(access: self, peer: peer)
    let window = NSWindow(contentViewController: NSHostingController(rootView: view))
    window.title = "Screen Sharing · \(peer.name)"
    window.styleMask = [.titled, .closable]
    window.isReleasedWhenClosed = false
    settings?.close()
    settings = window
    window.center()
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
  }

  func save(
    id: UUID, host: String, user: String, password: Data, automatic: Bool, mode: ScreenSharingMode
  ) async throws {
    guard enabled.contains(id) else { throw CancellationError() }
    let probe = try await LoginSSH.check(host: host, user: user)
    try Task.checkCancellation()
    guard enabled.contains(id) else { throw CancellationError() }
    var mac = HeadlessMac(
      id: id, host: host, user: user, fingerprint: probe.fingerprint, automatic: automatic,
      preferredSharingMode: mode)
    if let previous = saved[id], previous.binding == mac.binding {
      mac.lastSharingHost = previous.lastSharingHost
    }
    cancel(id)
    try LoginVault.save(password, for: mac)
    saved[id] = mac
    observe(id)
    persist()
    messages[id] = "Ready for \(host)"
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
    let disconnected = self.online.subtracting(online)
    let started = current.subtracting(enabled)
    for id in enabled.subtracting(current) {
      discovery[id] = nil
      cancel(id)
    }
    if !active { closeSettings() }
    self.enabled = current
    self.online = online
    for id in started { observe(id) }
    for id in current {
      if online.contains(id) {
        dismissed.remove(id)
        if !busy.contains(id) && jobs[id] != nil { cancel(id) }
      } else if started.contains(id) || disconnected.contains(id) {
        watch(id)
      }
    }
  }

  private func observe(_ id: UUID) {
    discovery[id] = nil
    dismissed.remove(id)
    guard enabled.contains(id), let mac = saved[id], mac.id == id, mac.automatic else { return }
    discovery[id] = HeadlessDiscovery(host: mac.host) { [weak self] in
      guard let self, !online.contains(id) else { return }
      watch(id)
    }
  }

  func cancel(_ id: UUID) {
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
      jobs[id] == nil, !dismissed.contains(id)
    else { return }
    jobs[id] = Task { [weak self] in
      var normalReplies = 0
      for _ in 0..<25 {
        do {
          try await Task.sleep(for: .seconds(4))
          let login = try await LoginSSH.Login(mac)
          try Task.checkCancellation()
          if login.probe.locked {
            Self.logger.notice("Verified FileVault prompt detected")
            self?.connect(id, detected: login)
            return
          }
          normalReplies += 1
          if normalReplies >= 2 { break }
        } catch HeadlessError.prompt {
          if !Task.isCancelled {
            Self.logger.error("FileVault SSH prompt unavailable")
            self?.messages[id] = HeadlessError.prompt.localizedDescription
          }
          break
        } catch HeadlessError.identity {
          if !Task.isCancelled { self?.messages[id] = HeadlessError.identity.localizedDescription }
          break
        } catch {
          if Task.isCancelled { return }
        }
      }
      if !Task.isCancelled { self?.jobs[id] = nil }
    }
  }

  func connect(_ id: UUID) {
    connect(id, detected: nil)
  }

  private func connect(_ id: UUID, detected: LoginSSH.Login?) {
    guard let mac = saved[id], mac.id == id, enabled.contains(id), !busy.contains(id) else {
      return
    }
    cancel(id)
    busy.insert(id)
    jobs[id] = Task { [weak self] in
      guard let self else { return }
      do {
        messages[id] = "Checking \(mac.host)…"
        let login: LoginSSH.Login
        if let detected { login = detected } else { login = try await LoginSSH.Login(mac) }
        let route = try await HeadlessStartup.waitForDesktop(
          detected: login.probe, fingerprint: mac.fingerprint,
          probe: {
            try await LoginSSH.check(
              host: mac.host, user: mac.user, pin: mac.fingerprint, route: $0)
          },
          unlock: {
            try await self.unlock(mac, login: login)
          },
          ready: {
            self.messages[id] = "Waiting for Screen Sharing…"
            let routes = await SharingService.routes(mac.host)
            return SharingService.ordered(routes, for: mac)
          })
        try Task.checkCancellation()
        guard let url = route.url(for: mac) else { throw HeadlessError.address }
        if case .ipv6 = route {
          Self.logger.notice("Screen Sharing verified on IPv6")
        } else {
          Self.logger.notice("Screen Sharing verified on IPv4")
        }
        let app = URL(fileURLWithPath: "/System/Applications/Utilities/Screen Sharing.app")
        _ = try await NSWorkspace.shared.open(
          [url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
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
      } catch {
        if !Task.isCancelled {
          Self.logger.error("Headless connection stopped")
          dismissed.insert(id)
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
    let context = UnlockApproval(mac)
    approvals[mac.id] = context
    defer {
      context.invalidate()
      if approvals[mac.id] === context { approvals[mac.id] = nil }
    }
    messages[mac.id] = "Approve on this Mac…"
    var password = try await Task.detached(priority: .userInitiated) {
      try context.readPassword()
    }.value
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
  @discardableResult
  static func waitForDesktop(
    detected initial: LoginProbe, fingerprint: String,
    probe: (SharingRoute) async throws -> LoginProbe, unlock: () async throws -> Void,
    ready: () async -> [SharingRoute],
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
    while now() < deadline {
      try Task.checkCancellation()
      for route in await ready() {
        try Task.checkCancellation()
        guard now() < deadline else { break }
        do {
          let state = try await probe(route)
          try Task.checkCancellation()
          guard state.fingerprint == fingerprint else { throw HeadlessError.identity }
          if !state.locked && now() < deadline { return route }
        } catch HeadlessError.unavailable {
          // During startup the sharing service and SSH may return in either order.
        }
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
