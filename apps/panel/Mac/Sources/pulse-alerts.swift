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
  }

  func set(_ kind: PulseAlert, enabled value: Bool) {
    guard running, value != enabled.contains(kind) else { return }
    if value {
      checkAccess(enabling: kind)
    } else {
      monitors.removeValue(forKey: kind)?.cancel()
      enabled.remove(kind)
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
        return
      }
      if let kind {
        enabled.insert(kind)
        save()
      }
      for kind in enabled where monitors[kind] == nil {
        monitors[kind] = monitor(kind)
      }
    }
  }

  private func monitor(_ kind: PulseAlert) -> Task<Void, Never> {
    Task { [weak self, sample] in
      var gate = PulseAlertGate()
      let source = PulseAlertReader()
      while !Task.isCancelled {
        let reading: PulseReading?
        if let sample { reading = await sample(kind) } else { reading = await source.read(kind) }
        guard !Task.isCancelled, let muted = self?.muted else { return }
        for notice in gate.changes(kind, reading: reading, muted: muted) {
          guard !Task.isCancelled else { return }
          await self?.send(notice)
        }
        try? await Task.sleep(for: kind.interval, tolerance: kind.interval / 10)
      }
    }
  }
}
