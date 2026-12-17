import Foundation
import Network

@MainActor
public final class Connections {
  public var status: (UUID, Bool) -> Void = { _, _ in }
  public var message: (UUID, Message) -> Void = { _, _ in }
  public var problem: (UUID, String) -> Void = { _, _ in }
  public var prefersDirectWiFi: (UUID) -> Bool = { _ in false }
  private let store: TrustStore
  private var channels = [UUID: Channel]()
  private var retries = [UUID: Task<Void, Never>]()
  private var delays = [UUID: Int]()
  private var denied = Set<UUID>()
  private var active = false
  private let open: (TrustedPeer, String, Channel) throws -> Void

  public convenience init(store: TrustStore) {
    self.init(store: store) { peer, secret, channel in
      let service = LinkDiscovery.service(for: peer.id)
      if peer.receiving {
        try channel.listen(code: secret, port: .any, service: service, invitation: false)
      } else {
        try channel.connect(service: service, code: secret)
      }
    }
  }

  init(store: TrustStore, open: @escaping (TrustedPeer, String, Channel) throws -> Void) {
    self.store = store
    self.open = open
  }

  public func resume() {
    active = true
    refresh()
  }

  public func refresh() {
    let allowed = Set(store.peers.filter(\.enabled).map(\.id))
    denied.formIntersection(allowed)
    for id in Set(channels.keys).union(retries.keys).subtracting(allowed) { close(id) }
    for id in allowed where channels[id] == nil && retries[id] == nil { connect(id) }
  }

  public func suspend() {
    active = false
    for id in Set(channels.keys).union(retries.keys) { close(id) }
  }

  public func reconnect(_ id: UUID) {
    denied.remove(id)
    close(id)
    connect(id)
  }

  private func close(_ id: UUID) {
    retries.removeValue(forKey: id)?.cancel()
    delays[id] = nil
    if let channel = channels.removeValue(forKey: id) {
      channel.stop()
      status(id, false)
    }
  }

  public func send(_ message: Message, to id: UUID) {
    channels[id]?.send(message)
  }

  public func transport(for id: UUID) -> LinkTransport {
    channels[id]?.transport ?? .unknown
  }

  private func connect(_ id: UUID, localRetry: Bool = false) {
    guard active, !denied.contains(id),
      let peer = store.peers.first(where: { $0.id == id && $0.enabled })
    else { return }
    let secret: String
    do { secret = try store.secret(for: id) } catch {
      // vx-bot/NOTE: Only a user-initiated retry should repeat a denied Keychain prompt.
      denied.insert(id)
      problem(id, error.localizedDescription)
      return
    }
    let direct = !localRetry && prefersDirectWiFi(id)
    let channel = Channel(coalescingScroll: true, prefersDirectWiFi: direct)
    channels[id] = channel
    channel.onReady = { [weak self, weak channel] in
      guard let self, let channel, channels[id] === channel else { return }
      delays[id] = nil
      status(id, true)
    }
    channel.onMessage = { [weak self, weak channel] value in
      guard let self, let channel, channels[id] === channel else { return }
      message(id, value)
    }
    channel.onClose = { [weak self, weak channel] reason in
      guard let self, let channel, channels[id] === channel else { return }
      channels[id] = nil
      let delay = min((delays[id] ?? 0) * 2, 10)
      delays[id] = max(1, delay)
      retries[id] = Task { [weak self] in
        do { try await Task.sleep(for: .seconds(max(1, delay))) } catch { return }
        self?.retries[id] = nil
        // vx-bot/NOTE: Give the LAN one attempt after a peer-enabled connection fails.
        // The receiver must remain reachable over both transports.
        self?.connect(id, localRetry: direct && !peer.receiving)
      }
      status(id, false)
      if peer.receiving { problem(id, reason) }
    }
    do { try open(peer, secret, channel) } catch {
      channel.onClose("Link couldn’t open a local connection.")
    }
  }
}
