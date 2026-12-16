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
  var committed = [UUID]()
  for pairing in [controller, receiver] {
    pairing.onSave = { id, name, key in
      ids.insert(id)
      secrets[name] = key
    }
    pairing.onCommit = { id in committed.append(id) }
    pairing.onRollback = { _ in Issue.record("A completed pairing lost its saved key.") }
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
  #expect(committed.count == 2)
  #expect(Set(committed) == ids)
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

@Test @MainActor func unconfirmedKeysNeverActivate() {
  for receiving in [false, true] {
    for locked in [false, true] {
      let pairing = Pairing(name: "Air", receiving: receiving)
      let memory = MemorySecrets()
      let store = memory.open()
      memory.locked = locked
      var rollbacks = 0
      var failures = 0
      pairing.onSave = { id, name, key in
        let peer = TrustedPeer(
          id: id, name: name, receiving: receiving, edge: .full, enabled: false, input: false)
        try store.save(peer, secret: key)
      }
      pairing.onCommit = { _ in Issue.record("Unconfirmed trust was activated.") }
      pairing.onRollback = { id in
        rollbacks += 1
        try? store.forget(id)
      }
      pairing.onEnd = { reason in if !reason.isEmpty { failures += 1 } }
      let key = PairingKey().publicKey
      pairing.channel.onMessage(receiving ? .accept("Mini", key) : .offer(UUID(), "Mini", key))
      #expect(store.peers.count == (locked ? 0 : 1))
      #expect(store.peers.allSatisfy { !$0.enabled })
      #expect(failures == (locked ? 1 : 0))
      pairing.channel.onClose("Lost connection")
      pairing.channel.onMessage(.paired)
      pairing.cancel()
      #expect(failures == 1)
      #expect(rollbacks == (locked ? 0 : 1))
      #expect(store.peers.isEmpty && memory.keys.isEmpty)
    }
  }
}

@Test @MainActor func deniedKeysWaitForRetryOrReenable() throws {
  let memory = MemorySecrets()
  let store = memory.open()
  var peer = TrustedPeer(
    id: UUID(), name: "Mini", receiving: false, edge: .full, enabled: true, input: true)
  try store.save(peer, secret: Channel.makeCode())
  var opened = [UUID]()
  var denied = [UUID]()
  let pool = Connections(store: store) { mac, _, _ in opened.append(mac.id) }
  defer { pool.suspend() }
  pool.problem = { id, _ in denied.append(id) }
  memory.locked = true
  pool.resume()
  pool.refresh()
  pool.suspend()
  pool.resume()
  #expect(denied == [peer.id])
  memory.locked = false
  pool.refresh()
  #expect(opened.isEmpty)
  pool.reconnect(peer.id)
  #expect(opened == [peer.id])
  memory.locked = true
  pool.reconnect(peer.id)
  #expect(denied == [peer.id, peer.id])
  peer.enabled = false
  store.update(peer)
  pool.refresh()
  memory.locked = false
  peer.enabled = true
  store.update(peer)
  pool.refresh()
  #expect(opened == [peer.id, peer.id])
}
