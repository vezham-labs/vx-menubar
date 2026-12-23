import Foundation

// vx-bot/NOTE: The power service can expose an active charging policy that
// differs from the last value selected in Settings. Keep this read optional.
// Parse only scalar property-list values and never unarchive system objects.
enum PulseChargeLimit {
  static func read() -> Int? {
    let path = URL(filePath: "/Library/Preferences/com.apple.powerd.charging.plist")
    guard let file = try? FileHandle(forReadingFrom: path) else { return nil }
    defer { try? file.close() }
    guard let data = try? file.read(upToCount: 65_537), data.count <= 65_536,
      let outer = try? PropertyListSerialization.propertyList(from: data, format: nil)
        as? [String: Any],
      let policies = outer["policies"] as? Data
    else { return nil }
    return limit(in: policies)
  }

  static func limit(in data: Data) -> Int? {
    guard data.count <= 65_536,
      let root = try? PropertyListSerialization.propertyList(from: data, format: nil)
        as? [String: Any],
      let records = root["$objects"] as? [Any]
    else { return nil }
    return records.compactMap { record -> Int? in
      guard let values = record as? [String: Any], values["terminated"] as? Bool == false,
        let level = values["soclimit"] as? Int, (80..<100).contains(level)
      else { return nil }
      return level
    }.min()
  }
}
