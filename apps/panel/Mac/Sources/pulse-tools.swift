import Combine
import Foundation
import IOKit.pwr_mgt

@MainActor
final class PulseTools: ObservableObject {
  private enum Target {
    case mac, display

    var assertion: CFString {
      switch self {
      case .mac: kIOPMAssertPreventUserIdleSystemSleep as CFString
      case .display: kIOPMAssertPreventUserIdleDisplaySleep as CFString
      }
    }

    var name: String { self == .mac ? "Mac" : "display" }
  }

  var onNotice: (String) -> Void = { _ in }
  private var mode: AwakeMode?
  private var remaining: Duration?
  private var end: ContinuousClock.Instant?
  private let clock: () -> ContinuousClock.Instant
  @Published private(set) var paused: PulseDeskState.Pause?
  @Published private var held: [Target: IOPMAssertionID] = [:]
  @Published var error: String?
  var awake: Bool { held[.mac] != nil }
  var screen: Bool { held[.display] != nil }

  private let create: (CFString, CFString) -> IOPMAssertionID?
  private let release: (IOPMAssertionID) -> IOReturn
  private let desk: @MainActor () -> PulseDeskState

  init(
    create: @escaping (CFString, CFString) -> IOPMAssertionID? = PulseTools.createAssertion,
    release: @escaping (IOPMAssertionID) -> IOReturn = IOPMAssertionRelease,
    clock: @escaping () -> ContinuousClock.Instant = { .now },
    desk: @escaping @MainActor () -> PulseDeskState = PulseDeskState.current
  ) {
    self.clock = clock
    self.create = create
    self.release = release
    self.desk = desk
  }

  isolated deinit {
    timer?.cancel()
    monitor?.cancel()
    for id in held.values { _ = release(id) }
  }

  func toggleAwake() { toggle(.mac) }
  func toggleScreen() { toggle(.display) }

  private var timer: Task<Void, Never>?
  private var monitor: Task<Void, Never>?
  private var deskMonitor: PulseDeskMonitor?
  @Published private(set) var deadline: Date?
  @Published private(set) var activeClients = [String]()
  @Published private(set) var watchingAI = false
  var enabled: Bool { awake || screen }

  var sessionActive: Bool { enabled || paused != nil }

  func begin(_ mode: AwakeMode, duration: AwakeDuration) {
    shutdown()
    guard !enabled else { return }
    let state = desk()
    if mode.requiresDesk, let issue = state.issue {
      error = issue
      return
    }
    self.mode = mode
    watchingAI = duration == .ai
    if duration.rawValue > 0 { remaining = .seconds(duration.rawValue * 60) }
    if let reason = state.pause(for: mode, awaitingPower: false) {
      pause(reason)
    } else {
      guard acquire(mode) else { return }
      let action =
        mode.keepsDisplayAwake ? "Keeping the screen and tasks awake" : "Keeping tasks awake"
      onNotice(action + " · " + duration.title)
    }
    deskMonitor = PulseDeskMonitor { [weak self] in self?.checkDesk() }
    let reader = watchingAI ? PulseAIReader() : nil
    monitor = Task { [weak self] in
      while !Task.isCancelled {
        if let clients = await reader?.sample() {
          guard !Task.isCancelled else { return }
          self?.updateAI(clients)
        }
        try? await Task.sleep(for: .seconds(10))
        guard !Task.isCancelled else { return }
        self?.checkDesk()
      }
    }
  }

  private func acquire(_ mode: AwakeMode) -> Bool {
    toggle(mode.keepsDisplayAwake ? .display : .mac)
    guard enabled else {
      let failure = error
      shutdown()
      error = failure
      return false
    }
    paused = nil
    if watchingAI {
      updateAI([])
    } else if let remaining {
      self.remaining = nil
      expire(after: remaining)
    }
    return true
  }

  @discardableResult
  func checkDesk() -> Bool {
    guard let mode else { return false }
    if let reason = desk().pause(
      for: mode, awaitingPower: paused == .battery, awaitingOpen: paused == .closedHeat
    ) {
      pause(reason)
      return false
    }
    if paused != nil {
      guard acquire(mode) else { return false }
      let suffix =
        deadline.map { " · " + PulseAwakeButton.remaining($0.timeIntervalSinceNow) + " left" } ?? ""
      onNotice("Awake resumed" + suffix)
    }
    return enabled
  }

  private func pause(_ reason: PulseDeskState.Pause) {
    guard paused != reason else { return }
    if enabled {
      stop(.display)
      stop(.mac)
      guard !enabled else { return }
    }
    if let end, !watchingAI {
      let time = clock().duration(to: end)
      guard time > .zero else {
        shutdown()
        return
      }
      remaining = time
    }
    cancelTimer()
    activeClients = []
    paused = reason
    let message = "Awake paused. " + reason.rawValue
    error = message
    onNotice(message)
  }

  func updateAI(_ clients: [String]) {
    guard watchingAI, enabled else { return }
    if activeClients != clients { activeClients = clients }
    if clients.isEmpty {
      if deadline == nil { expire(after: .seconds(300)) }
    } else if deadline != nil {
      cancelTimer()
    }
  }

  private func cancelTimer() {
    timer?.cancel()
    timer = nil
    deadline = nil
    end = nil
  }

  private func expire(after time: Duration) {
    deadline = Date().addingTimeInterval(time / .seconds(1))
    end = clock() + time
    timer = Task { [weak self] in
      try? await Task.sleep(for: time)
      if !Task.isCancelled {
        self?.finish(expired: true)
      }
    }
  }

  func shutdown() { finish(expired: false) }

  private func finish(expired: Bool) {
    let active = sessionActive
    let quiet = expired && watchingAI
    monitor?.cancel()
    monitor = nil
    deskMonitor = nil
    mode = nil
    paused = nil
    remaining = nil
    watchingAI = false
    activeClients = []
    cancelTimer()
    error = nil
    stop(.display)
    stop(.mac)
    if active && !enabled {
      onNotice(quiet ? "Awake ended after five quiet minutes." : "Awake is off.")
    }
  }

  private func toggle(_ target: Target) {
    error = nil
    if held[target] != nil {
      stop(target)
      return
    }
    let reason = "Panel is keeping the \(target.name) awake."
    guard let id = create(target.assertion, reason as CFString), id != kIOPMNullAssertionID else {
      error = "Couldn’t keep the \(target.name) awake."
      return
    }
    held[target] = id
  }

  private func stop(_ target: Target) {
    guard let id = held[target] else { return }
    guard release(id) == kIOReturnSuccess else {
      error = "Couldn’t release the \(target.name) sleep restriction. Try again."
      return
    }
    held[target] = nil
  }

  nonisolated private static func createAssertion(_ type: CFString, _ reason: CFString)
    -> IOPMAssertionID?
  {
    var id = IOPMAssertionID(kIOPMNullAssertionID)
    let status = IOPMAssertionCreateWithName(
      type, IOPMAssertionLevel(kIOPMAssertionLevelOn), reason, &id)
    return status == kIOReturnSuccess ? id : nil
  }
}
