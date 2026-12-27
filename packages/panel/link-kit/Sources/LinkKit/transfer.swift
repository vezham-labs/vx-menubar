import CryptoKit
import Foundation

public enum TransferKind: String, Codable, Sendable {
  case text, image, file

  public var limit: Int {
    switch self {
    case .text: 1 << 20
    case .image: 12 << 20
    case .file: 32 << 20
    }
  }

  public func allows(name: String, size: Int) -> Bool {
    guard (0...limit).contains(size), size > 0 || self == .file,
      (1...255).contains(name.utf8.count), name.first != ".", name.last != ".",
      name == name.trimmingCharacters(in: .whitespacesAndNewlines),
      name.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:").union(.newlines)) == nil
    else { return false }
    return !name.unicodeScalars.contains {
      $0.properties.generalCategory == .control || $0.properties.isBidiControl
    }
  }

  fileprivate func accepts(_ data: Data) -> Bool {
    switch self {
    case .file: true
    case .text: String(data: data, encoding: .utf8) != nil
    case .image:
      data.count >= 33
        && data.starts(with: [
          137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82,
        ])
    }
  }
}

public struct TransferOffer: Codable, Equatable, Sendable {
  public let id: UUID
  public let kind: TransferKind
  public let name: String
  public let size: Int
  public let digest: Data

  public init(id: UUID, kind: TransferKind, name: String, size: Int, digest: Data) {
    self.id = id
    self.kind = kind
    self.name = name
    self.size = size
    self.digest = digest
  }
}

public enum TransferMessage: Codable, Equatable, Sendable {
  case offer(TransferOffer)
  case accept(UUID)
  case chunk(UUID, Int, Data)
  case ack(UUID, Int)
  case cancel(UUID)

  public var id: UUID {
    switch self {
    case .offer(let offer): offer.id
    case .accept(let id), .chunk(let id, _, _), .ack(let id, _), .cancel(let id): id
    }
  }
}

public struct Transfer: Sendable {
  public enum Phase: Sendable {
    case idle, offering, pending, sending, receiving, sent, received, cancelled, failed
  }

  public private(set) var phase: Phase = .idle
  public private(set) var offer: TransferOffer?
  private var payload = Data()
  private var incomingDigest = SHA256()
  private var offset = 0
  private static let chunkSize = 8 * 1024

  public init() {}

  public var received: Data? { phase == .received ? payload : nil }

  public var progress: Double {
    guard let offer else { return 0 }
    if phase == .sent || phase == .received { return 1 }
    return Double(offset) / Double(max(1, offer.size))
  }

  public mutating func start(kind: TransferKind, name: String, data: Data) -> TransferMessage? {
    guard phase == .idle, kind.allows(name: name, size: data.count), kind.accepts(data) else {
      return nil
    }
    let item = TransferOffer(
      id: UUID(), kind: kind, name: name, size: data.count, digest: Data(SHA256.hash(data: data)))
    offer = item
    payload = data
    phase = .offering
    return .offer(item)
  }

  public mutating func accept() -> TransferMessage? {
    guard phase == .pending, let offer else { return nil }
    // vx-bot/NOTE: Only reserve the bounded payload after local approval.
    payload.reserveCapacity(offer.size)
    phase = .receiving
    return .accept(offer.id)
  }

  public mutating func cancel() -> TransferMessage? {
    guard let offer, active else { return nil }
    finish(.cancelled)
    return .cancel(offer.id)
  }

  public mutating func reset() { self = Transfer() }

  public mutating func receive(_ message: TransferMessage) -> TransferMessage? {
    if case .offer(let item) = message {
      guard phase == .idle, item.kind.allows(name: item.name, size: item.size),
        item.digest.count == SHA256.Digest.byteCount
      else {
        if active && offer?.id == item.id { finish(.failed) }
        return .cancel(item.id)
      }
      offer = item
      phase = .pending
      return nil
    }
    guard let offer, active, message.id == offer.id else { return nil }
    // vx-bot/NOTE: One outstanding chunk per peer binds every ACK to one exact offset.
    let next = min(offer.size, offset + Self.chunkSize)
    switch message {
    case .cancel:
      finish(.cancelled)
      return nil
    case .accept where phase == .offering:
      phase = .sending
      return chunk(offer)
    case .ack(_, let end) where phase == .sending && end == next:
      offset = end
      if offset < offer.size { return chunk(offer) }
      finish(.sent)
      return nil
    case .chunk(_, let start, let bytes)
    where phase == .receiving && start == offset && bytes.count == next - offset:
      // vx-bot/NOTE: Input shares this queue. Check each validated chunk once
      // so the final ACK never has to scan the entire file.
      incomingDigest.update(data: bytes)
      payload.append(bytes)
      offset = next
      if offset == offer.size {
        guard Data(incomingDigest.finalize()) == offer.digest, offer.kind.accepts(payload) else {
          finish(.failed)
          return .cancel(offer.id)
        }
        phase = .received
      }
      return .ack(offer.id, offset)
    default:
      finish(.failed)
      return .cancel(offer.id)
    }
  }

  private var active: Bool {
    phase == .offering || phase == .pending || phase == .sending || phase == .receiving
  }

  private func chunk(_ item: TransferOffer) -> TransferMessage {
    let start = payload.startIndex + offset
    let end = min(payload.endIndex, start + Self.chunkSize)
    return .chunk(item.id, offset, payload.subdata(in: start..<end))
  }

  private mutating func finish(_ phase: Phase) {
    self.phase = phase
    payload = Data()
    incomingDigest = SHA256()
    offset = 0
  }
}
