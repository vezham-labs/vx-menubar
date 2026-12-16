import Foundation
import Security

public struct TrustedPeer: Identifiable, Equatable, Sendable, Codable {
  public let id: UUID
  public let name: String
  public let receiving: Bool
  public var enabled: Bool

  // vx-bot/NOTE: Input access and edge placement belong to this Mac. They are
  // never authorized by decoding a trusted pairing.
  public var input = false
  public var edge: Edge = .full

  private enum CodingKeys: CodingKey { case id, name, receiving, enabled }

  public init(id: UUID, name: String, receiving: Bool, enabled: Bool) {
    self.id = id
    self.name = name
    self.receiving = receiving
    self.enabled = enabled
  }
}

@MainActor
protocol PeerSecrets {
  func insert(_ secret: Data, for id: UUID) throws
  func read(_ id: UUID) throws -> Data
  func remove(_ id: UUID) throws
}

private enum TrustError: LocalizedError {
  case invalid, unavailable
  case keychain(OSStatus)

  var errorDescription: String? {
    switch self {
    case .invalid: "The Link pairing is invalid. Pair the Macs again."
    case .unavailable: "This Mac isn’t enabled for Link."
    case .keychain(let status): "Link couldn’t access the pairing key in Keychain (\(status))."
    }
  }
}

private struct PeerKeychain: PeerSecrets {
  private func query(_ id: UUID) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "app.vezham.panel.link",
      kSecAttrAccount as String: id.uuidString,
      kSecAttrSynchronizable as String: false,
    ]
  }

  func insert(_ secret: Data, for id: UUID) throws {
    var item = query(id)
    item[kSecValueData as String] = secret
    let status = SecItemAdd(item as CFDictionary, nil)
    guard status == errSecSuccess else { throw TrustError.keychain(status) }
  }

  func read(_ id: UUID) throws -> Data {
    var request = query(id)
    request[kSecReturnData as String] = true
    request[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: CFTypeRef?
    let status = SecItemCopyMatching(request as CFDictionary, &result)
    guard status == errSecSuccess else { throw TrustError.keychain(status) }
    guard let bytes = result as? Data else { throw TrustError.invalid }
    return bytes
  }

  func remove(_ id: UUID) throws {
    let status = SecItemDelete(query(id) as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw TrustError.keychain(status)
    }
  }
}

@MainActor
public final class TrustStore {
  private let secrets: any PeerSecrets
  private let write: (Data) -> Void
  public private(set) var peers: [TrustedPeer] = []

  public convenience init(defaults: UserDefaults) {
    let key = "panel.link.trustedPeers"
    self.init(secrets: PeerKeychain(), metadata: defaults.data(forKey: key)) {
      defaults.set($0, forKey: key)
    }
  }

  init(secrets: any PeerSecrets, metadata: Data?, write: @escaping (Data) -> Void) {
    self.secrets = secrets
    self.write = write
    if let metadata, let decoded = try? JSONDecoder().decode([TrustedPeer].self, from: metadata),
      Set(decoded.map(\.id)).count == decoded.count
    {
      peers = decoded
    }
  }

  public func save(_ peer: TrustedPeer, secret: String) throws {
    let bytes = Data(secret.utf8)
    guard !peers.contains(where: { $0.id == peer.id }), valid(bytes) else {
      throw TrustError.invalid
    }
    let next = peers + [peer]
    let metadata = try JSONEncoder().encode(next)
    // vx-bot/NOTE: Insert only. A reused UUID must never replace an existing relationship's key.
    try secrets.insert(bytes, for: peer.id)
    peers = next
    write(metadata)
  }

  public func secret(for id: UUID) throws -> String {
    guard peers.contains(where: { $0.id == id && $0.enabled }) else { throw TrustError.unavailable }
    let bytes = try secrets.read(id)
    guard valid(bytes) else { throw TrustError.invalid }
    return String(decoding: bytes, as: UTF8.self)
  }

  public func update(_ peer: TrustedPeer) {
    guard let index = peers.firstIndex(where: { $0.id == peer.id }),
      peers[index].receiving == peer.receiving, peers[index].name == peer.name
    else { return }
    var next = peers
    next[index] = peer
    if let metadata = try? JSONEncoder().encode(next) {
      peers = next
      write(metadata)
    }
  }

  public func forget(_ id: UUID) throws {
    guard var peer = peers.first(where: { $0.id == id }) else { return }
    // vx-bot/NOTE: Revoke access even if Keychain is locked. Keep a disabled entry for retry.
    peer.enabled = false
    update(peer)
    try secrets.remove(id)
    let next = peers.filter { $0.id != id }
    let metadata = try JSONEncoder().encode(next)
    peers = next
    write(metadata)
  }

  private func valid(_ bytes: Data) -> Bool {
    bytes.count == 24 && bytes.allSatisfy { "23456789ABCDEFGHJKLMNPQRSTUVWXYZ".utf8.contains($0) }
  }
}
