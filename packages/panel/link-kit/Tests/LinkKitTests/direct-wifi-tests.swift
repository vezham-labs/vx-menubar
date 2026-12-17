import Foundation
import Testing

@testable import LinkKit

@Test func reportsOnlyTheSelectedRoute() {
  #expect(LinkTransport(interface: "awdl0") == .directWiFi)
  #expect(LinkTransport(interface: "awdl1") == .directWiFi)
  #expect(LinkTransport(interface: "en0") == .localNetwork)
  #expect(LinkTransport(interface: nil) == .unknown)
  #expect(LinkTransport(interface: "") == .unknown)
}

@Test @MainActor func directFailureRetriesOnlyTheInitiatorOnLAN() async throws {
  let store = MemorySecrets().open()
  let air = TrustedPeer(id: UUID(), name: "Air", receiving: false, enabled: true)
  let mini = TrustedPeer(id: UUID(), name: "Mini", receiving: true, enabled: true)
  let other = TrustedPeer(id: UUID(), name: "Other", receiving: false, enabled: true)
  for peer in [air, mini, other] { try store.save(peer, secret: Channel.makeCode()) }
  var attempts = [UUID: [Channel]]()
  let links = Connections(store: store) { peer, _, channel in
    attempts[peer.id, default: []].append(channel)
  }
  defer { links.suspend() }
  links.prefersDirectWiFi = { $0 != other.id }
  links.resume()
  let client = try #require(attempts[air.id]?.first)
  let server = try #require(attempts[mini.id]?.first)
  #expect(client.prefersDirectWiFi)
  #expect(server.prefersDirectWiFi)
  #expect(attempts[other.id]?.first?.prefersDirectWiFi == false)
  client.onReady()
  client.onClose("Disconnected")
  server.onClose("Listener closed")
  for _ in 0..<80 where attempts[air.id]?.count != 2 || attempts[mini.id]?.count != 2 {
    try await Task.sleep(for: .milliseconds(25))
  }
  #expect(attempts[air.id]?.last?.prefersDirectWiFi == false)
  #expect(attempts[mini.id]?.count == 2)
  #expect(attempts[mini.id]?.last?.prefersDirectWiFi == true)
  #expect(attempts[other.id]?.count == 1)
  links.reconnect(air.id)
  #expect(attempts[air.id]?.last?.prefersDirectWiFi == true)
  client.onClose("Stale close")
  #expect(attempts[air.id]?.count == 3)
}

@Test @MainActor func stoppingDirectLookupCancelsItsFallback() async throws {
  let channel = Channel(prefersDirectWiFi: true)
  var opened = false
  var closed = false
  channel.onReady = { opened = true }
  channel.onClose = { _ in closed = true }
  try channel.connect(service: LinkDiscovery.service(for: UUID()), code: Channel.makeCode())
  channel.stop()
  try await Task.sleep(for: .milliseconds(3200))
  #expect(!opened && !closed && !channel.ready)
  #expect(channel.transport == .unknown)
}
