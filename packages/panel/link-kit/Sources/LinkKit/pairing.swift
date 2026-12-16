import CryptoKit
import Foundation

// vx-bot/NOTE: Even a recording of the invitation and its printed key must not
// reveal the long-term reconnect secret. Only public keys travel over the link.
struct PairingKey {
  private let key = Curve25519.KeyAgreement.PrivateKey()
  var publicKey: Data { key.publicKey.rawRepresentation }

  func secret(with other: Data, id: UUID) throws -> String {
    guard other != publicKey else { throw Failure.invalid }
    let peer = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: other)
    let shared = try key.sharedSecretFromKeyAgreement(with: peer)
    let bytes = shared.hkdfDerivedSymmetricKey(
      using: SHA256.self, salt: Data(id.uuidString.utf8),
      sharedInfo: Data("app.vezham.panel.link".utf8), outputByteCount: 24)
    let alphabet = Array("23456789ABCDEFGHJKLMNPQRSTUVWXYZ")
    return bytes.withUnsafeBytes { buffer in String(buffer.map { alphabet[Int($0 & 31)] }) }
  }
}

@MainActor
public final class Pairing {
  public let channel = Channel()
  public var onSave: (UUID, String, String) throws -> Void = { _, _, _ in throw Failure.invalid }
  public var onEnd: (String) -> Void = { _ in }
  private let key = PairingKey()
  private let id = UUID()
  private let name: String
  private let receiving: Bool
  private var pending: (UUID, String, String)?
  private var saved = false
  private var timeout: Task<Void, Never>?

  public init(name: String, receiving: Bool) {
    self.name = Self.title(name)
    self.receiving = receiving
    channel.onReady = { [weak self] in
      guard let self else { return }
      self.timeout = Task { [weak self] in
        do { try await Task.sleep(for: .seconds(15)) } catch { return }
        self?.finish("Pairing timed out.")
      }
      if receiving { self.channel.send(.offer(self.id, self.name, self.key.publicKey)) }
    }
    channel.onClose = { [weak self] in self?.finish($0) }
    channel.onMessage = { [weak self] in self?.receive($0) }
  }

  private static func title(_ name: String) -> String {
    let short = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    return short.isEmpty ? "Mac" : String(short.prefix(63))
  }

  private func receive(_ message: Message) {
    do {
      switch message {
      case .offer(let id, let name, let remote) where !receiving && pending == nil:
        pending = (id, Self.title(name), try key.secret(with: remote, id: id))
        channel.send(.accept(self.name, key.publicKey))
      case .accept(let name, let remote) where receiving && !saved:
        try onSave(id, Self.title(name), key.secret(with: remote, id: id))
        saved = true
        channel.send(.paired)
      case .paired where !receiving:
        guard let pending else { throw Failure.invalid }
        try onSave(pending.0, pending.1, pending.2)
        saved = true
        finish("")
      default: throw Failure.invalid
      }
    } catch Failure.invalid {
      finish("Unexpected pairing message. Start a new invitation.")
    } catch {
      finish("Couldn’t save the pairing. Check your login keychain.")
    }
  }

  private func finish(_ reason: String) {
    cancel()
    onEnd(saved ? "" : reason)
  }

  public func cancel() {
    timeout?.cancel()
    pending = nil
    channel.stop()
  }
}
