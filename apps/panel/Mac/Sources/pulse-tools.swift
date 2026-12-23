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

  init(
    create: @escaping (CFString, CFString) -> IOPMAssertionID? = PulseTools.createAssertion,
    release: @escaping (IOPMAssertionID) -> IOReturn = IOPMAssertionRelease
  ) {
    self.create = create
    self.release = release
  }

  isolated deinit {
    timer?.cancel()
    for id in held.values { _ = release(id) }
  }

  func toggleAwake() { toggle(.mac) }
  func toggleScreen() { toggle(.display) }

  private var timer: Task<Void, Never>?
  @Published private(set) var deadline: Date?
  var enabled: Bool { awake || screen }

  func begin(_ mode: AwakeMode, duration: AwakeDuration) {
    shutdown()
    guard !enabled else { return }
    toggle(mode == .display ? .display : .mac)
    guard enabled, duration != .untilOff else { return }
    deadline = Date().addingTimeInterval(Double(duration.rawValue * 60))
    timer = Task { [weak self] in
      try? await Task.sleep(for: .seconds(duration.rawValue * 60))
      if !Task.isCancelled { self?.shutdown() }
    }
  }

  func shutdown() {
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
