import Foundation

// vx-bot/NOTE: The JSON frame includes base64 overhead and a message envelope.
// No opaque record is posted until the receiver independently verifies its type.
public struct NativeGesture: Equatable, Codable, Sendable {
  public static let maximumSize = 10 * 1024
  public let archive: Data

  public init?(_ archive: Data) {
    guard (4...Self.maximumSize).contains(archive.count) else { return nil }
    self.archive = archive
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    guard let packet = Self(try container.decode(Data.self)) else {
      throw DecodingError.dataCorruptedError(
        in: container, debugDescription: "Invalid gesture size")
    }
    self = packet
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(archive)
  }
}
