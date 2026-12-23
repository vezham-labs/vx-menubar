import Foundation

enum PulseAlert: String, CaseIterable, Sendable {
  case camera, microphone, battery, disk

  var title: String {
    switch self {
    case .camera: "Camera in use"
    case .microphone: "Microphone in use"
    case .battery: "Low Bluetooth accessory battery"
    case .disk: "Low startup disk space"
    }
  }

  var interval: Duration {
    switch self {
    case .camera, .microphone: .seconds(2)
    case .battery: .seconds(120)
    case .disk: .seconds(300)
    }
  }
}

enum PulseReading: Sendable {
  case recording(Set<String?>)
  case batteries([String: Int])
  case disk(free: Int64, total: Int64)
}

struct PulseNotice: Sendable, Equatable {
  let kind: PulseAlert
  var appID: String?
  var detail: String?
}

struct PulseAlertGate {
  private var active = Set<String?>()

  mutating func changes(
    _ kind: PulseAlert, reading: PulseReading?, muted: Set<String>
  ) -> [PulseNotice] {
    guard let reading else { return [] }
    let prior = active
    switch reading {
    case .recording(let apps):
      active = apps
      let known = apps.subtracting(prior).compactMap { $0 }.sorted()
      var notices = known.filter { !muted.contains($0) }.map { PulseNotice(kind: kind, appID: $0) }
      if apps.contains(nil) && !prior.contains(nil) { notices.append(PulseNotice(kind: kind)) }
      return notices
    case .batteries(let levels):
      let low = levels.filter { (0..<20).contains($0.value) }
      active = Set(low.keys)
      return low.keys.sorted().compactMap { name in
        guard !prior.contains(name), let level = low[name] else { return nil }
        return PulseNotice(kind: .battery, detail: "\(name) · \(level)% remaining")
      }
    case .disk(let free, let total):
      guard free >= 0, total > 0, free <= total else { return [] }
      guard free < 30_000_000_000 && free * 10 < total else {
        active.removeAll()
        return []
      }
      guard active.insert(nil).inserted else { return [] }
      let available = ByteCountFormatter.string(fromByteCount: free, countStyle: .file)
      return [PulseNotice(kind: .disk, detail: "\(available) available")]
    }
  }
}
