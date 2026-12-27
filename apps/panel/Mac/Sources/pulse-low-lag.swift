import AppKit
import Combine

@MainActor
final class PulseLowLag: ObservableObject {
  enum Phase { case off, requesting, active, stopping, retry, restoring }
  enum Request { case pause, restore }

  @Published private(set) var phase = Phase.off
  @Published var message: String?
  var needsRecoveryControl: Bool { phase != .off || message != nil }

  typealias Watch = (@escaping @MainActor () -> Void) throws -> AnyObject
  private static let recoveryKey = "panel.pulse.awdlRestorationPending"
  private let defaults: UserDefaults?
  private let watch: Watch?
  private var networkWatch: AnyObject?
  private let wifi: () -> Bool
  private let awdl: () -> Bool?
  private let open: (Bool) throws -> any PulseAdminSession
  private let clock: () -> ContinuousClock.Instant
  private var observer: AnyCancellable?
  private var monitor: Task<Void, Never>?
  private var session: (any PulseAdminSession)?
  private var deadline = ContinuousClock.now
  private var linked = false

  convenience init() {
    self.init(
      defaults: .standard,
      wifi: { PulseWatchdog.radioOn }, awdl: { PulseWatchdog.interfaceUp },
      watch: { try PulseWiFiWatch(changed: $0) },
      open: { try PulseWatchdog(.lowLag, restoreOnly: $0) })
    observer = NSWorkspace.shared.notificationCenter.publisher(
      for: NSWorkspace.willSleepNotification
    )
    .sink { [weak self] _ in self?.prepareForSleep() }
  }

  init(
    defaults: UserDefaults? = nil,
    wifi: @escaping () -> Bool, awdl: @escaping () -> Bool?,
    clock: @escaping () -> ContinuousClock.Instant = { .now },
    watch: Watch? = nil, open: @escaping (Bool) throws -> any PulseAdminSession
  ) {
    self.defaults = defaults
    self.watch = watch
    self.wifi = wifi
    self.awdl = awdl
    self.clock = clock
    self.open = open
    if let defaults, defaults.bool(forKey: Self.recoveryKey) {
      if awdl() == true {
        defaults.removeObject(forKey: Self.recoveryKey)
      } else {
        phase = .retry
      }
    }
  }

  func linkChanged(_ connected: Bool) {
    linked = connected
    if connected { stop() }
  }

  func canStart(linked: Bool) -> Bool {
    guard phase == .off else { return false }
    if linked || self.linked {
      message = "Finish pairing and disconnect Panel Link before starting Low Lag."
    } else if !wifi() {
      message = "Turn Wi-Fi on before starting Low Lag."
    } else if awdl() != true {
      message = "AWDL is already off or unavailable. Panel left it unchanged."
    } else {
      return true
    }
    return false
  }

  func confirm(_ request: Request, linked: Bool) {
    // vx-bot/NOTE: The menu and dashboard share a session. A stale alert
    // in either window cannot authorize the opposite operation.
    let retry = request == .restore
    guard phase == (retry ? .retry : .off), retry || canStart(linked: linked) else { return }
    if retry { message = nil }
    if retry && awdl() == true {
      defaults?.removeObject(forKey: Self.recoveryKey)
      phase = .off
      return
    }
    if !retry {
      do {
        networkWatch = try watch? { [weak self] in
          guard let self, self.phase == .active || self.phase == .requesting else { return }
          self.stop()
          self.message = "Wi-Fi changed. Low Lag is stopping and restoring peer-to-peer Wi-Fi."
        }
      } catch {
        message = "Couldn’t monitor Wi-Fi changes. Low Lag stayed off."
        return
      }
      // vx-bot/NOTE: A pause may outlive Panel before we observe the first interface change.
      defaults?.set(true, forKey: Self.recoveryKey)
    }
    do {
      session = try open(retry)
    } catch {
      if !retry { defaults?.removeObject(forKey: Self.recoveryKey) }
      networkWatch = nil
      message = "Couldn’t start the administrator request."
      return
    }
    phase = retry ? .restoring : .requesting
    deadline = clock() + .seconds(PulseAdminHeartbeat.limit(restoreOnly: retry))
    monitor = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(500))
        guard !Task.isCancelled, let self else { return }
        self.check()
      }
    }
  }

  func check() {
    guard let session else { return }
    let recovering = phase == .stopping || phase == .restoring
    var result = session.result
    if result == nil && recovering {
      if clock() >= deadline || (phase == .restoring && !session.renew()) { result = .retry }
    }
    // A missed helper reply must leave Restore available if AWDL is still down.
    if let result {
      session.release()
      networkWatch = nil
      self.session = nil
      monitor?.cancel()
      monitor = nil
      let declinedStart = phase != .restoring && result == .declined
      if !declinedStart && awdl() != true {
        phase = .retry
        message = "Panel couldn’t verify AWDL was restored. Choose Restore to try again."
        return
      }
      if phase == .requesting {
        message = "Low Lag didn’t start. Approval was cancelled or AWDL wasn’t available."
      }
      defaults?.removeObject(forKey: Self.recoveryKey)
      phase = .off
      return
    }
    guard phase == .requesting || phase == .active else { return }
    let up = awdl()
    guard !linked, clock() < deadline, wifi(), let up else {
      stop()
      return
    }
    // vx-bot/NOTE: Never fight macOS if it reactivates peer-to-peer Wi-Fi.
    if up && phase == .active {
      stop()
      return
    }
    guard session.renew() else {
      message = "Safety monitoring stopped. Checking peer-to-peer Wi-Fi."
      stop()
      return
    }
    if !up && phase == .requesting { phase = .active }
  }

  func stop() {
    guard phase == .requesting || phase == .active else { return }
    networkWatch = nil
    session?.release()
    deadline = clock() + .seconds(10)
    phase = .stopping
  }

  func shutdown() {
    networkWatch = nil
    session?.release()
    monitor?.cancel()
    monitor = nil
    session = nil
    phase = .off
  }

  func prepareForSleep() {
    guard session != nil else { return }
    stop()
    // vx-bot/NOTE: NSWorkspace permits a brief synchronous sleep delay. Give
    // the independent watchdog one tick to restore the interface before sleep.
    let limit = ContinuousClock.now + .seconds(2)
    while awdl() == false && ContinuousClock.now < limit {
      Thread.sleep(forTimeInterval: 0.05)
    }
    check()
  }
}
