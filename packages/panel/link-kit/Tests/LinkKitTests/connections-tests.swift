import Foundation
import Testing

@testable import LinkKit

@Test @MainActor func newSecretSurvivesInvitation() async throws {
  let controller = Pairing(name: "Air", receiving: false)
  let receiver = Pairing(name: "Mini", receiving: true)
  defer {
    controller.cancel()
    receiver.cancel()
  }
  var secrets = [String: String]()
  var ids = Set<UUID>()
  var errors = [String]()
  var finished = 0
  for pairing in [controller, receiver] {
    pairing.onSave = { id, name, key in
      ids.insert(id)
      secrets[name] = key
    }
    pairing.onEnd = { reason in
      if !reason.isEmpty { errors.append(reason) }
      finished += 1
    }
  }
  let code = Channel.makeCode()
  try receiver.channel.listen(code: code, port: .any, loopback: true)
  for _ in 0..<60 where receiver.channel.listeningPort == nil {
    try await Task.sleep(for: .milliseconds(50))
  }
  try controller.channel.connect(
    host: "127.0.0.1", code: code, port: #require(receiver.channel.listeningPort))
  for _ in 0..<100 where finished < 2 { try await Task.sleep(for: .milliseconds(50)) }
  #expect(finished == 2)
  #expect(errors.isEmpty)
  #expect(ids.count == 1)
  #expect(Set(secrets.keys) == ["Air", "Mini"])
  #expect(secrets["Air"] == secrets["Mini"])
  #expect(secrets["Air"] != code)
}

@Test @MainActor func separateConnectionsRespectPauseAndSleep() async throws {
  let store = MemorySecrets().open()
  var a = TrustedPeer(
    id: UUID(), name: "Mini", receiving: false, edge: .upper, enabled: true, input: true)
  let b = TrustedPeer(
    id: UUID(), name: "Air", receiving: false, edge: .lower, enabled: true, input: true)
  for peer in [a, b] { try store.save(peer, secret: Channel.makeCode()) }
  var channels = [UUID: Channel]()
  let pool = Connections(store: store) { peer, _, channel in channels[peer.id] = channel }
  defer { pool.suspend() }
  var connected = Set<UUID>()
  pool.status = { id, live in if live { connected.insert(id) } else { connected.remove(id) } }
  pool.resume()
  channels[a.id]?.onReady()
  channels[b.id]?.onReady()
  #expect(connected == [a.id, b.id])
  let first = try #require(channels[a.id])
  first.onClose("Lost network")
  #expect(connected == [b.id])
  for _ in 0..<60 where channels[a.id] === first { try await Task.sleep(for: .milliseconds(50)) }
  #expect(channels[a.id] !== first)
  first.onReady()
  #expect(connected == [b.id])
  channels[a.id]?.onReady()
  #expect(connected == [a.id, b.id])
  a.enabled = false
  store.update(a)
  pool.refresh()
  #expect(connected == [b.id])
  pool.suspend()
  #expect(connected.isEmpty)
  channels.removeAll()
  pool.resume()
  #expect(Set(channels.keys) == [b.id])
}
