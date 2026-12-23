import Foundation

enum PulseAlert: String, CaseIterable, Sendable {
  case camera, microphone, battery, disk, cpu, awake

  static var readings: [Self] { allCases.filter { $0 != .awake } }

  var group: Self { self == .microphone ? .camera : self }

  var title: String {
    switch self {
    case .camera: "Camera in use"
    case .microphone: "Microphone in use"
    case .battery: "Low Bluetooth accessory battery"
    case .disk: "Low startup disk space"
    case .cpu: "Sustained high CPU use"
    case .awake: "Awake status changes"
    }
  }

  var interval: Duration? {
    switch self {
    case .camera, .microphone, .cpu: .seconds(2)
    case .battery: .seconds(120)
    case .disk: .seconds(300)
    case .awake: nil
    }
  }
}

enum PulseReading: Sendable {
  case recording(Set<String?>)
  case batteries([String: Int])
  case disk(free: Int64, total: Int64)
  case cpu(Double, at: ContinuousClock.Instant)
}

struct PulseNotice: Sendable, Equatable {
  let kind: PulseAlert
  var appID: String?
  var detail: String?
  var both = false

  // vx-bot/NOTE: Never attribute one device to the other device’s owner.
  // Mute stays scoped to a known bundle, including in a combined notification.
  static func grouped(_ starts: [Self]) -> [Self] {
    let cameras = Set(starts.filter { $0.kind == .camera }.map(\.appID))
    let microphones = Set(starts.filter { $0.kind == .microphone }.map(\.appID))
    let shared = cameras.intersection(microphones)
    return starts.compactMap { notice in
      guard shared.contains(notice.appID) else { return notice }
      switch notice.kind {
      case .camera: return PulseNotice(kind: .camera, appID: notice.appID, both: true)
      case .microphone: return nil
      default: return notice
      }
    }
  }
}

struct PulseAlertGate {
  private var active = Set<String?>()
  private var cpu = PulseCPUAdvisory()

  mutating func changes(
    _ kind: PulseAlert, reading: PulseReading?, muted: Set<String>
  ) -> [PulseNotice] {
    guard let reading else {
      if kind == .cpu { cpu = PulseCPUAdvisory() }
      return []
    }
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
    case .cpu(let percent, let time):
      let wasActive = cpu.active
      cpu.append(percent, at: time)
      guard cpu.active, !wasActive else { return [] }
      return [PulseNotice(kind: .cpu, detail: PulseCPUAdvisory.message)]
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
