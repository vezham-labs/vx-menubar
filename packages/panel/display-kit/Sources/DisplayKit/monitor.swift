import Foundation
import IOKit.graphics

public enum Control: UInt8, CaseIterable, Codable, Sendable {
  case brightness = 0x10
  case contrast = 0x12
  case volume = 0x62
  case mute = 0x8D
}

public enum DDC {
  public static func packet(_ control: Control, value: UInt16? = nil) -> [UInt8] {
    packet(code: control.rawValue, value: value)
  }

  // vx-bot/REF: MonitorControl Arm64DDC.swift and IntelDDC.swift (MIT).
  // IOAV supplies the virtual host byte itself. IOKit expects it in the packet.
  static func packet(code: UInt8, value: UInt16?, includeHost: Bool = false) -> [UInt8] {
    var bytes: [UInt8] = [0x82, 1, code]
    if let value {
      bytes = [0x84, 3, code, UInt8(value >> 8), UInt8(truncatingIfNeeded: value)]
    }
    let host: UInt8 = includeHost || value != nil ? 0x51 : 0
    let checksum = bytes.reduce(0x6E ^ host, ^)
    if includeHost { bytes.insert(0x51, at: 0) }
    return bytes + [checksum]
  }

  public static func parse(_ bytes: [UInt8], for control: Control) -> Level? {
    parse(bytes, for: control, profile: DDCControlSettings())
  }

  static func parse(_ bytes: [UInt8], for control: Control, profile: DDCControlSettings) -> Level? {
    guard bytes.count == 11, bytes[0] == 0x6E, bytes[1] & 0x7F == 8,
      bytes[2] == 2, bytes[3] == 0, bytes[4] == profile.commands(for: control).first,
      bytes.reduce(0x50, ^) == 0
    else { return nil }
    let maximum = UInt16(bytes[6]) << 8 | UInt16(bytes[7])
    let current = UInt16(bytes[8]) << 8 | UInt16(bytes[9])
    return Level(current: current, reportedMaximum: maximum, control: control, profile: profile)
  }
}

public struct ScreenIdentity: Hashable, Sendable {
  public let id: UInt32
  public let name: String
  public let serial: UInt32
  public let location: String?
  public let isVirtual: Bool
  var fingerprint = DisplayFingerprint()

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
    guard !isVirtual else { return nil }
    let matches = candidates.compactMap { candidate -> (Self, Int)? in
      guard !candidate.isVirtual,
        serial == 0 || candidate.serial == 0 || serial == candidate.serial,
        let score = fingerprint.score(against: candidate.fingerprint)
      else { return nil }
      let samePort = location?.isEmpty == false && location == candidate.location
      let sameSerial = serial != 0 && serial == candidate.serial
      let sameName = !name.isEmpty && name.caseInsensitiveCompare(candidate.name) == .orderedSame
      guard samePort || sameName || score > 0 else { return nil }
      return (candidate, (samePort ? 16 : 0) + (sameSerial ? 8 : 0) + (sameName ? 1 : 0) + score)
    }
    guard let top = matches.map(\.1).max() else { return nil }
    // vx-bot/NOTE: Never pick a bus by enumeration order when identical panels tie.
    let best = matches.filter { $0.1 == top }
    return best.count == 1 ? best[0].0 : nil
  }
}

struct DisplayFingerprint: Hashable, Sendable {
  var vendor = 0
  var model = 0
  var year = 0
  var week = 0
  var width = 0
  var height = 0

  init() {}

  init(properties: [String: Any]) {
    vendor = properties[kDisplayVendorID] as? Int ?? 0
    model = properties[kDisplayProductID] as? Int ?? 0
    year = properties[kDisplayYearOfManufacture] as? Int ?? 0
    week = properties[kDisplayWeekOfManufacture] as? Int ?? 0
    width = (properties[kDisplayHorizontalImageSize] as? Int ?? 0) / 10
    height = (properties[kDisplayVerticalImageSize] as? Int ?? 0) / 10
  }

  init(edid: String) {
    // vx-bot/REF: IORegistry's EDID UUID contains bytes 8...23 of the EDID base block.
    guard let bytes = UUID(uuidString: edid)?.uuid else { return }
    vendor = Int(bytes.0) << 8 | Int(bytes.1)
    model = Int(bytes.3) << 8 | Int(bytes.2)
    week = Int(bytes.8)
    year = bytes.9 == 0 ? 0 : 1990 + Int(bytes.9)
    width = Int(bytes.13)
    height = Int(bytes.14)
  }

  func score(against other: Self) -> Int? {
    guard vendor == 0 || other.vendor == 0 || vendor == other.vendor,
      model == 0 || other.model == 0 || model == other.model
    else { return nil }
    guard vendor > 0, model > 0, vendor == other.vendor, model == other.model else { return 0 }
    let date = year > 0 && year == other.year && week == other.week
    let size = width > 0 && height > 0 && width == other.width && height == other.height
    return 4 + (date ? 1 : 0) + (size ? 1 : 0)
  }
}
