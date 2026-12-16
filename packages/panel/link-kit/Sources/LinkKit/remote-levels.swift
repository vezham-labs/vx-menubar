public struct RemoteLevels: Codable, Equatable, Identifiable, Sendable {
  public let id: String
  public let name: String
  public let brightness: Double?
  public let contrast: Double?
  public let volume: Double?
  public let muted: Bool?

  public init(
    id: String, name: String, brightness: Double? = nil, contrast: Double? = nil,
    volume: Double? = nil, muted: Bool? = nil
  ) {
    self.id = id
    self.name = name
    self.brightness = brightness
    self.contrast = contrast
    self.volume = volume
    self.muted = muted
  }
}
