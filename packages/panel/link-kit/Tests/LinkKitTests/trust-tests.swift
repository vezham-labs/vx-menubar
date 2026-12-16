import Foundation
import Testing

@testable import LinkKit

@MainActor
final class MemorySecrets: PeerSecrets {
  enum Fault: Error { case locked, missing, duplicate }
  var keys: [UUID: Data] = [:]
  var metadata: Data?
  var locked = false

  func open() -> TrustStore {
    TrustStore(secrets: self, metadata: metadata) { self.metadata = $0 }
  }

  func insert(_ secret: Data, for id: UUID) throws {
    guard !locked else { throw Fault.locked }
    guard keys[id] == nil else { throw Fault.duplicate }
    keys[id] = secret
  }

  func read(_ id: UUID) throws -> Data {
    guard !locked else { throw Fault.locked }
    guard let bytes = keys[id] else { throw Fault.missing }
    return bytes
  }

  func remove(_ id: UUID) throws {
    guard !locked else { throw Fault.locked }
    keys[id] = nil
  }
}

@MainActor
struct TrustStoreTests {
  private func peer(id: UUID = UUID(), receiving: Bool = false) -> TrustedPeer {
    TrustedPeer(
      id: id, name: "Mac", receiving: receiving, edge: .upper, enabled: true, input: false)
  }

  @Test func secretsAreSeparateAndNamesAreNotIdentifiers() throws {
    let memory = MemorySecrets()
    let store = memory.open()
    let a = peer()
    let b = peer(receiving: true)
    let firstKey = Channel.makeCode()
    let secondKey = Channel.makeCode()
    try store.save(a, secret: firstKey)
    try store.save(b, secret: secondKey)
    let data = try #require(memory.metadata)
    #expect(data.range(of: Data(firstKey.utf8)) == nil)
    #expect(data.range(of: Data(secondKey.utf8)) == nil)
    let reloaded = memory.open()
    #expect(reloaded.peers == [a, b])
    #expect(try reloaded.secret(for: a.id) == firstKey)
    #expect(try reloaded.secret(for: b.id) == secondKey)
    try reloaded.forget(a.id)
    #expect(memory.keys[a.id] == nil)
    #expect(memory.open().peers == [b])
    #expect(try reloaded.secret(for: b.id) == secondKey)
  }

  @Test func updatesKeepIdentityAndRespectRevocation() throws {
    let memory = MemorySecrets()
    let store = memory.open()
    var mac = peer()
    let key = Channel.makeCode()
    try store.save(mac, secret: key)
    store.update(peer())
    store.update(peer(id: mac.id, receiving: true))
    #expect(store.peers == [mac])
    mac.edge = .lower
    mac.enabled = false
    mac.input = true
    store.update(mac)
    #expect(memory.open().peers == [mac])
    #expect(throws: (any Error).self) { _ = try memory.open().secret(for: mac.id) }
    mac.enabled = true
    store.update(mac)
    #expect(try memory.open().secret(for: mac.id) == key)
  }

  @Test func unavailableKeychainNeverEstablishesTrust() throws {
    let memory = MemorySecrets()
    let store = memory.open()
    let mac = peer(receiving: true)
    let key = Channel.makeCode()
    memory.locked = true
    #expect(throws: MemorySecrets.Fault.locked) { try store.save(mac, secret: key) }
    #expect(store.peers.isEmpty && memory.metadata == nil)
    memory.locked = false
    try store.save(mac, secret: key)
    memory.locked = true
    #expect(throws: MemorySecrets.Fault.locked) { _ = try store.secret(for: mac.id) }
    #expect(throws: MemorySecrets.Fault.locked) { try store.forget(mac.id) }
    memory.locked = false
    let reloaded = memory.open()
    let disabled = try #require(reloaded.peers.first)
    #expect(!disabled.enabled && !disabled.input)
    #expect(throws: (any Error).self) { _ = try reloaded.secret(for: mac.id) }
    try reloaded.forget(mac.id)
    #expect(memory.open().peers.isEmpty && memory.keys.isEmpty)
  }

  @Test func invalidOrReusedKeysNeverReplaceAPairing() throws {
    let memory = MemorySecrets()
    let store = memory.open()
    let mac = peer()
    for invalid in ["", String(repeating: "0", count: 24), Channel.makeCode() + "A"] {
      #expect(throws: (any Error).self) { try store.save(mac, secret: invalid) }
    }
    #expect(memory.keys.isEmpty && memory.metadata == nil)
    let key = Channel.makeCode()
    try store.save(mac, secret: key)
    #expect(throws: (any Error).self) { try store.save(mac, secret: Channel.makeCode()) }
    #expect(try store.secret(for: mac.id) == key)
    memory.keys[mac.id] = Data()
    #expect(throws: (any Error).self) { _ = try store.secret(for: mac.id) }
    memory.keys[mac.id] = nil
    #expect(throws: MemorySecrets.Fault.missing) { _ = try store.secret(for: mac.id) }
    try store.forget(mac.id)
    #expect(memory.open().peers.isEmpty)
  }

  @Test func orphanedKeysAndInvalidMetadataAreNotTrusted() throws {
    let memory = MemorySecrets()
    let mac = peer()
    let key = Channel.makeCode()
    memory.keys[mac.id] = Data(key.utf8)
    for corrupt in [Data(), try JSONEncoder().encode([mac, mac])] {
      memory.metadata = corrupt
      let store = memory.open()
      #expect(store.peers.isEmpty)
      #expect(throws: (any Error).self) { _ = try store.secret(for: mac.id) }
      #expect(throws: MemorySecrets.Fault.duplicate) {
        try store.save(mac, secret: Channel.makeCode())
      }
      #expect(memory.keys[mac.id] == Data(key.utf8))
    }
  }
}
