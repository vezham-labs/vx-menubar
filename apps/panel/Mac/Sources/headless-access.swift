import AppKit
import LinkKit
import LocalAuthentication
import Network
import SwiftUI

@MainActor
final class HeadlessAccess: ObservableObject {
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

  func save(id: UUID, host: String, user: String, password: Data, automatic: Bool) async throws {
    guard enabled.contains(id) else { throw CancellationError() }
    let probe = try await LoginSSH.check(host: host, user: user)
    try Task.checkCancellation()
    guard enabled.contains(id) else { throw CancellationError() }
    let mac = HeadlessMac(
      id: id, host: host, user: user, fingerprint: probe.fingerprint, automatic: automatic)
    cancel(id)
    try LoginVault.save(password, for: mac)
    saved[id] = mac
    observe(id)
    persist()
    messages[id] = "Ready for \(host)"
    if automatic && probe.locked { connect(id, detected: probe) }
  }

  private func persist() {
    defaults.set(try? JSONEncoder().encode(saved), forKey: Self.storageKey)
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
          let probe = try await LoginSSH.check(host: mac.host, user: mac.user, pin: mac.fingerprint)
          try Task.checkCancellation()
          if probe.locked {
            self?.connect(id, detected: probe)
            return
          }
          normalReplies += 1
          if normalReplies >= 2 { break }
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

  private func connect(_ id: UUID, detected: LoginProbe?) {
    guard let mac = saved[id], mac.id == id, enabled.contains(id), !busy.contains(id) else {
      return
    }
    cancel(id)
    busy.insert(id)
    jobs[id] = Task { [weak self] in
      guard let self else { return }
      do {
        messages[id] = "Checking \(mac.host)…"
        try await HeadlessStartup.waitForDesktop(
          detected: detected, fingerprint: mac.fingerprint,
          probe: { try await LoginSSH.check(host: mac.host, user: mac.user, pin: mac.fingerprint) },
          unlock: {
            try await self.unlock(mac)
          },
          ready: {
            self.messages[id] = "Waiting for Screen Sharing…"
            return await SharingService.ready(mac.host)
          })
        try Task.checkCancellation()
        guard let url = mac.sharingURL else { throw HeadlessError.address }
        let app = URL(fileURLWithPath: "/System/Applications/Utilities/Screen Sharing.app")
        _ = try await NSWorkspace.shared.open(
          [url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        if !Task.isCancelled { messages[id] = "Screen Sharing opened" }
      } catch {
        if !Task.isCancelled {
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

  private func unlock(_ mac: HeadlessMac) async throws {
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
    messages[mac.id] = "Unlocking FileVault…"
    _ = try await LoginSSH.check(
      host: mac.host, user: mac.user, pin: mac.fingerprint, password: password)
    try Task.checkCancellation()
  }
}

// vx-bot/NOTE: Use the verified discovery result for approval. A second probe during
// boot may already look like normal SSH. LoginSSH checks the key and FileVault banner
// again on the connection carrying the password, even if a different client unlocks first.
@MainActor
enum HeadlessStartup {
  static func waitForDesktop(
    detected: LoginProbe?, fingerprint: String,
    probe: () async throws -> LoginProbe, unlock: () async throws -> Void,
    ready: () async -> Bool,
    now: () -> ContinuousClock.Instant = { .now },
    sleep: (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
  ) async throws {
    try Task.checkCancellation()
    let initial: LoginProbe
    if let detected {
      initial = detected
    } else {
      initial = try await probe()
    }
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
      if await ready() {
        try Task.checkCancellation()
        do {
          let state = try await probe()
          try Task.checkCancellation()
          guard state.fingerprint == fingerprint else { throw HeadlessError.identity }
          if !state.locked { return }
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

private enum SharingService {
  static func ready(_ host: String) async -> Bool {
    let connection = NWConnection(host: .init(host), port: 5900, using: .tcp)
    return await withCheckedContinuation { answer in
      // vx-bot/NOTE: Receiving the server greeting confirms Screen Sharing is
      // accepting clients. A socket can connect before the login window is ready.
      connection.receive(minimumIncompleteLength: 4, maximumLength: 12) { data, _, _, _ in
        connection.cancel()
        answer.resume(returning: data?.starts(with: "RFB ".utf8) == true)
      }
      connection.start(queue: .global(qos: .utility))
      DispatchQueue.global().asyncAfter(deadline: .now() + 4) { connection.cancel() }
    }
  }
}
