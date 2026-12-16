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
  // vx-bot/NOTE: Stage a disabled peer. A failed Keychain write on either Mac must not grant access.
  public var onSave: (UUID, String, String) throws -> Void = { _, _, _ in throw Failure.invalid }
  public var onCommit: (UUID) -> Void = { _ in }
  public var onRollback: (UUID) -> Void = { _ in }
  public var onAuthenticated: () -> Void = {}
  public var onEnd: (String) -> Void = { _ in }
  private let key = PairingKey()
  private let id = UUID()
  private let name: String
  private let receiving: Bool
  private var staged: UUID?
  private var committed = false
  private var finished = false
  private var timeout: Task<Void, Never>?

  public init(name: String, receiving: Bool) {
    self.name = Self.title(name)
    self.receiving = receiving
    channel.onReady = { [weak self] in
      guard let self else { return }
      self.onAuthenticated()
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
    guard !finished, !committed else { return }
    do {
      switch message {
      case .offer(let id, let name, let remote) where !receiving && staged == nil:
        try onSave(id, Self.title(name), key.secret(with: remote, id: id))
        staged = id
        channel.send(.accept(self.name, key.publicKey))
      case .accept(let name, let remote) where receiving && staged == nil:
        try onSave(id, Self.title(name), key.secret(with: remote, id: id))
        staged = id
        channel.send(.paired)
      case .paired:
        guard let id = staged else { throw Failure.invalid }
        staged = nil
        committed = true
        onCommit(id)
        if receiving {
          finish("")
        } else {
          // vx-bot/NOTE: Let the receiver close after reading this acknowledgement.
          channel.send(.paired)
        }
      default: throw Failure.invalid
      }
    } catch Failure.invalid {
      finish("Unexpected pairing message. Start a new invitation.")
    } catch {
      finish("Couldn’t save the pairing. Check your login keychain.")
    }
  }

  private func finish(_ reason: String) {
    guard !finished else { return }
    cancel()
    onEnd(committed ? "" : reason)
  }

  public func cancel() {
    guard !finished else { return }
    finished = true
    timeout?.cancel()
    channel.stop()
    if let id = staged {
      staged = nil
      onRollback(id)
    }
  }
}
