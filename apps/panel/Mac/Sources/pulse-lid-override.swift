import AppKit
import Combine
import IOKit

// A short, explicit session independent of the normal idle-sleep assertions.
// Never enable it from a preference, shortcut, login, wake or automatic resume.
@MainActor
final class PulseLidOverride: ObservableObject {
  enum Phase { case off, requesting, active, stopping, recovery, restoring }
  @Published private(set) var phase = Phase.off
  @Published private(set) var message: String?
  private(set) var deadline: Date?
  private static let key = "panel.pulse.sleepRestorationPending"
  private let defaults: UserDefaults
  private let state: () -> PulseDeskState
  private let disabled: () -> Bool?
  private let clock: () -> ContinuousClock.Instant
  private let open: (Bool) throws -> any PulseAdminSession
  private var session: (any PulseAdminSession)?
  private var monitor: PulseDeskMonitor?
  private var timer: Task<Void, Never>?
  private var expiration = ContinuousClock.now
  private var restoring = false

  init(
    defaults: UserDefaults = .standard,
    state: @escaping @MainActor () -> PulseDeskState = PulseDeskState.current,
    disabled: @escaping () -> Bool? = PulseLidOverride.readSleepFlag,
    clock: @escaping () -> ContinuousClock.Instant = { .now },
    open: @escaping (Bool) throws -> any PulseAdminSession = {
      try PulseWatchdog(.closedLid, restoreOnly: $0)
    }
  ) {
    self.defaults = defaults
    self.state = state
    self.disabled = disabled
    self.clock = clock
    self.open = open
    if defaults.bool(forKey: Self.key) {
      if disabled() == false {
        defaults.removeObject(forKey: Self.key)
      } else {
        phase = .recovery
        message = "Check whether another app is keeping sleep off before restoring."
      }
    }
  }

  nonisolated static func readSleepFlag() -> Bool? {
    let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
    guard root != IO_OBJECT_NULL else { return nil }
    defer { IOObjectRelease(root) }
    return IORegistryEntryCreateCFProperty(
      root, "SleepDisabled" as CFString, kCFAllocatorDefault, 0
    )?.takeRetainedValue() as? Bool
  }

  private func issue(starting: Bool) -> String? {
    let mac = state()
    guard mac.powered else { return "Keep the power adapter connected." }
    guard mac.thermal == .nominal || mac.thermal == .fair else {
      return "Let your Mac cool down before using closed-lid mode."
    }
    guard let level = mac.battery, level > 20 else { return "Charge the battery above 20%." }
    guard let closed = mac.lidClosed, !starting || !closed else {
      return "Open the lid before starting a session."
    }
    return nil
  }

  func confirm(restoreOnly: Bool) {
    guard session == nil, phase == (restoreOnly ? .recovery : .off) else { return }
    message = nil
    if restoreOnly {
      guard disabled() != false else {
        finish(.restored)
        return
      }
    } else {
      if let reason = issue(starting: true) {
        message = reason
        return
      }
      guard disabled() == false else {
        message = "Sleep is already disabled or its status is unavailable. Nothing changed."
        return
      }
    }
    restoring = restoreOnly
    defaults.set(true, forKey: Self.key)
    do {
      session = try open(restoreOnly)
    } catch {
      if !restoreOnly { defaults.removeObject(forKey: Self.key) }
      message = "Couldn’t open the administrator prompt."
      return
    }
    phase = restoreOnly ? .restoring : .requesting
    let limit = PulseAdminHeartbeat.limit(restoreOnly: restoreOnly)
    expiration = clock() + .seconds(limit)
    deadline = restoreOnly ? nil : Date().addingTimeInterval(Double(limit))
    monitor = PulseDeskMonitor { [weak self] in self?.check() }
    timer = Task { [weak self] in
      while !Task.isCancelled {
        do { try await Task.sleep(for: .seconds(1)) } catch { return }
        self?.check()
      }
    }
  }

  func check() {
    guard let session else { return }
    if let result = session.result {
      finish(result)
      return
    }
    // A stalled authorization dialog or helper must not hide recovery indefinitely.
    if phase == .stopping || phase == .restoring {
      if clock() >= expiration || (phase == .restoring && !session.renew()) { finish(.retry) }
      return
    }
    if clock() >= expiration {
      stop()
      return
    }
    let flag = disabled()
    if let reason = issue(starting: phase == .requesting && flag != true) {
      message = reason
      stop()
      return
    }
    guard let flag, flag || phase == .requesting else {
      stop()
      return
    }
    guard session.renew() else {
      message = "Safety monitoring stopped. Checking system sleep."
      stop()
      return
    }
    if flag && phase != .active { phase = .active }
  }

  func stop() {
    guard phase == .active || phase == .requesting else { return }
    session?.release()
    expiration = clock() + .seconds(10)
    phase = .stopping
  }

  func shutdown() {
    stop()
    session?.release()
    monitor = nil
    timer?.cancel()
  }

  private func finish(_ result: PulseAdminResult) {
    session?.release()
    session = nil
    monitor = nil
    timer?.cancel()
    timer = nil
    deadline = nil
    let declined = !restoring && result == .declined
    if disabled() == false || declined {
      defaults.removeObject(forKey: Self.key)
      phase = .off
      if declined { message = "Closed-lid session wasn’t approved or could not start." }
    } else {
      phase = .recovery
      message = "Sleep restoration could not be verified. Restore sleep before moving this Mac."
    }
  }
}
