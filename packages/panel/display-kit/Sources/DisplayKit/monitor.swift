import Foundation

public enum Control: UInt8, CaseIterable, Codable, Sendable {
  case brightness = 0x10
  case contrast = 0x12
  case volume = 0x62
  case mute = 0x8D
}

public struct Level: Sendable, Equatable {
  public let current: UInt16
  public let maximum: UInt16
  public init(current: UInt16, maximum: UInt16) {
    self.current = current
    self.maximum = max(1, maximum)
  }
  public var fraction: Double { Double(current) / Double(maximum) }
  public func scaled(_ value: Double) -> UInt16 {
    UInt16((max(0, min(1, value)) * Double(maximum)).rounded())
  }
}

public enum DDC {
  // vx-bot/REF: MonitorControl Arm64DDC.swift (MIT). The virtual host byte differs for reads.
  public static func packet(_ control: Control, value: UInt16? = nil) -> [UInt8] {
    var bytes: [UInt8] = [0x82, 1, control.rawValue]
    if let value {
      bytes = [0x84, 3, control.rawValue, UInt8(value >> 8), UInt8(truncatingIfNeeded: value)]
    }
    return bytes + [bytes.reduce(value == nil ? 0x6E : 0x6E ^ 0x51, ^)]
  }

  public static func parse(_ bytes: [UInt8], for control: Control) -> Level? {
    guard bytes.count == 11, bytes[0] == 0x6E, bytes[1] & 0x7F == 8,
      bytes[2] == 2, bytes[3] == 0, bytes[4] == control.rawValue, bytes.reduce(0x50, ^) == 0
    else { return nil }
    let maximum = UInt16(bytes[6]) << 8 | UInt16(bytes[7])
    let current = UInt16(bytes[8]) << 8 | UInt16(bytes[9])
    if control == .mute {
      guard current == 1 || current == 2 else { return nil }
      return Level(current: current, maximum: 2)
    }
    guard maximum > 0, current <= maximum else { return nil }
    return Level(current: current, maximum: maximum)
  }
}

public struct ScreenIdentity: Hashable, Sendable {
  public let id: UInt32
  public let name: String
  public let serial: UInt32
  public let location: String?
  public let isVirtual: Bool
  public init(
    id: UInt32, name: String, serial: UInt32, location: String? = nil, isVirtual: Bool = false
  ) {
    self.id = id
    self.name = name
    self.serial = serial
    self.location = location
    self.isVirtual = isVirtual
  }

  public func match(in candidates: [Self]) -> Self? {
    if let location, !location.isEmpty {
      let paths = candidates.filter { $0.location == location }
      if paths.count == 1 { return paths[0] }
    }
    let sameModel = candidates.filter {
      !name.isEmpty && $0.name.caseInsensitiveCompare(name) == .orderedSame
    }
    if serial != 0 {
      let sameSerial = sameModel.filter { $0.serial == serial }
      if sameSerial.count == 1 { return sameSerial[0] }
    }
    return sameModel.count == 1 && (serial == 0 || sameModel[0].serial == 0) ? sameModel[0] : nil
  }
}
