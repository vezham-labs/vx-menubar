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
    desk: @escaping @MainActor () -> PulseDeskState = PulseDeskState.current
  ) {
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
  @Published private(set) var deadline: Date?
  @Published private(set) var activeClients = [String]()
  @Published private(set) var watchingAI = false
  var enabled: Bool { awake || screen }

  func begin(_ mode: AwakeMode, duration: AwakeDuration) {
    shutdown()
    guard !enabled else { return }
    if mode == .desk, !checkDesk() { return }
    toggle(mode == .system ? .mac : .display)
    guard enabled else { return }
    watchingAI = duration == .ai
    if watchingAI {
      updateAI([])
    } else if duration != .untilOff {
      expire(after: duration.rawValue * 60)
    }
    guard watchingAI || mode == .desk else { return }
    let reader = watchingAI ? PulseAIReader() : nil
    monitor = Task { [weak self] in
      while !Task.isCancelled {
        if let clients = await reader?.sample() {
          guard !Task.isCancelled else { return }
          self?.updateAI(clients)
        }
        try? await Task.sleep(for: .seconds(10))
        if Task.isCancelled || (mode == .desk && self?.checkDesk() != true) { return }
      }
    }
  }

  func checkDesk() -> Bool {
    guard let issue = desk().issue else { return true }
    shutdown()
    if error == nil { error = issue }
    return false
  }

  func updateAI(_ clients: [String]) {
    guard watchingAI, enabled else { return }
    if activeClients != clients { activeClients = clients }
    if clients.isEmpty {
      if deadline == nil { expire(after: 300) }
    } else if deadline != nil {
      timer?.cancel()
      timer = nil
      deadline = nil
    }
  }

  private func expire(after seconds: Int) {
    deadline = Date().addingTimeInterval(Double(seconds))
    timer = Task { [weak self] in
      try? await Task.sleep(for: .seconds(seconds))
      if !Task.isCancelled { self?.shutdown() }
    }
  }

  func shutdown() {
    monitor?.cancel()
    monitor = nil
    watchingAI = false
    activeClients = []
    timer?.cancel()
    timer = nil
    deadline = nil
    error = nil
    stop(.display)
    stop(.mac)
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
