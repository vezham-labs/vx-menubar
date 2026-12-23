import Combine
import Foundation

@MainActor
final class PulseAlerts: NSObject, ObservableObject {
  typealias Access = @MainActor (PulseAlerts, Bool) async -> Bool
  typealias Sample = @Sendable (PulseAlert) async -> PulseReading?
  typealias Send = @MainActor (PulseNotice) async -> Void

  @Published private(set) var enabled: Set<PulseAlert>
  @Published private(set) var muted: Set<String>
  @Published private(set) var blocked = false
  @Published private(set) var checking = false

  private let defaults: UserDefaults
  private let access: Access
  private let sample: Sample?
  private let send: Send
  private var running = false
  private var permission: Task<Void, Never>?
  private var gates = [PulseAlert: PulseAlertGate]()
  private var monitors: [PulseAlert: Task<Void, Never>] = [:]

  override convenience init() {
    self.init(defaults: .standard, access: Self.authorize, sample: nil, send: Self.notify)
  }

  init(defaults: UserDefaults, access: @escaping Access, sample: Sample?, send: @escaping Send) {
    self.defaults = defaults
    self.access = access
    self.sample = sample
    self.send = send
    let saved = defaults.stringArray(forKey: "pulse.alerts") ?? []
    enabled = Set(saved.compactMap(PulseAlert.init(rawValue:)))
    muted = Set(defaults.stringArray(forKey: "pulse.alerts.muted") ?? [])
    super.init()
  }

  func start() {
    guard !running else { return }
    running = true
    refresh()
  }

  func shutdown() {
    running = false
    permission?.cancel()
    permission = nil
    checking = false
    for task in monitors.values { task.cancel() }
    monitors.removeAll()
    gates.removeAll()
  }

  func set(_ kind: PulseAlert, enabled value: Bool) {
    guard running, value != enabled.contains(kind) else { return }
    if value {
      checkAccess(enabling: kind)
    } else {
      enabled.remove(kind)
      gates[kind] = nil
      if !enabled.contains(where: { $0.group == kind.group }) {
        monitors.removeValue(forKey: kind.group)?.cancel()
      }
      save()
    }
  }

  func mute(_ id: String, muted value: Bool) {
    guard !id.isEmpty else { return }
    if value { muted.insert(id) } else { muted.remove(id) }
    defaults.set(muted.sorted(), forKey: "pulse.alerts.muted")
  }

  func refresh() {
    guard !enabled.isEmpty || blocked else { return }
    checkAccess(enabling: nil)
  }

  private func save() {
    defaults.set(enabled.map(\.rawValue).sorted(), forKey: "pulse.alerts")
  }

  private func checkAccess(enabling kind: PulseAlert?) {
    guard running, !checking else { return }
    checking = true
    permission = Task {
      let allowed = await access(self, kind != nil)
      guard !Task.isCancelled else { return }
      checking = false
      blocked = !allowed
      guard allowed else {
        for task in monitors.values { task.cancel() }
        monitors.removeAll()
        gates.removeAll()
        return
      }
      if let kind {
        enabled.insert(kind)
        save()
      }
      for group in Set(enabled.map(\.group)) where monitors[group] == nil {
        if let interval = group.interval { monitors[group] = monitor(group, interval: interval) }
      }
    }
  }

  func awakeChanged(_ body: String) {
    guard running, !blocked, enabled.contains(.awake) else { return }
    Task { [weak self] in
      guard let self, running, !blocked, enabled.contains(.awake) else { return }
      await send(PulseNotice(kind: .awake, detail: body))
    }
  }

  private func monitor(_ group: PulseAlert, interval: Duration) -> Task<Void, Never> {
    Task { [weak self, sample] in
      let source = PulseAlertReader()
      let kinds = PulseAlert.readings.filter { $0.group == group }
      while !Task.isCancelled {
        var readings = [PulseAlert: PulseReading]()
        for kind in kinds where self?.enabled.contains(kind) == true {
          guard !Task.isCancelled else { return }
          if let sample {
            readings[kind] = await sample(kind)
          } else {
            readings[kind] = await source.read(kind)
          }
        }
        guard !Task.isCancelled, let pending = self?.notices(kinds, readings: readings) else {
          return
        }
        for notice in pending {
          guard !Task.isCancelled else { return }
          guard self?.enabled.contains(notice.kind) == true else { continue }
          if let id = notice.appID, self?.muted.contains(id) == true { continue }
          var current = notice
          if self?.enabled.contains(.microphone) != true { current.both = false }
          await self?.send(current)
        }
        try? await Task.sleep(for: interval, tolerance: interval / 10)
      }
    }
  }

  private func notices(_ kinds: [PulseAlert], readings: [PulseAlert: PulseReading]) -> [PulseNotice]
  {
    var notices = [PulseNotice]()
    for kind in kinds where enabled.contains(kind) {
      notices += gates[kind, default: PulseAlertGate()].changes(
        kind, reading: readings[kind], muted: muted)
    }
    return PulseNotice.grouped(notices)
  }
}
