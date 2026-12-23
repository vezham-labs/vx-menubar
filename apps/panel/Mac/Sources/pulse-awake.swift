import IOKit
import IOKit.ps
import IOKit.pwr_mgt
import SwiftUI

struct PulseDeskState: Equatable {
  let powered: Bool
  let externalDisplay: Bool
  let thermal: ProcessInfo.ThermalState

  var battery: Int?
  var lidClosed: Bool?

  enum Pause: String {
    case battery = "Battery is at 10% or below. Connect power to resume."
    case power = "Connect power to resume closed-display mode."
    case display = "Reconnect the external display to resume."
    case heat = "Awake will resume when your Mac cools down."
    case closedHeat = "Open the lid and let your Mac cool down to resume."
  }

  func pause(for mode: AwakeMode, awaitingPower: Bool, awaitingOpen: Bool = false) -> Pause? {
    let hot = thermal != .nominal && thermal != .fair
    if mode.requiresDesk && ((lidClosed == true && hot) || (awaitingOpen && lidClosed != false)) {
      return .closedHeat
    }
    if !powered && (awaitingPower || battery.map { $0 <= 10 } == true) { return .battery }
    if hot { return .heat }
    guard mode.requiresDesk else { return nil }
    if !powered { return .power }
    if !externalDisplay { return .display }
    return nil
  }

  private static func batteryLevel(_ info: CFTypeRef) -> Int? {
    guard let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
    else { return nil }
    for source in list {
      guard
        let keys = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue()
          as? [String: Any], keys[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
        keys[kIOPSIsPresentKey] as? Bool != false,
        let current = keys[kIOPSCurrentCapacityKey] as? Double,
        let maximum = keys[kIOPSMaxCapacityKey] as? Double, maximum > 0,
        (0...maximum).contains(current)
      else { continue }
      return Int((100 * current / maximum).rounded())
    }
    return nil
  }

  @MainActor static func current() -> Self {
    let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue()
    let source = info.flatMap {
      IOPSGetProvidingPowerSourceType($0)?.takeUnretainedValue() as String?
    }
    return Self(
      powered: source == kIOPSACPowerValue, externalDisplay: Mirroring.hasExternalDisplay,
      thermal: ProcessInfo.processInfo.thermalState, battery: info.flatMap(batteryLevel),
      lidClosed: readLid())
  }

  private static func readLid() -> Bool? {
    let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
    guard root != IO_OBJECT_NULL else { return nil }
    defer { IOObjectRelease(root) }
    return IORegistryEntryCreateCFProperty(
      root, kAppleClamshellStateKey as CFString, kCFAllocatorDefault, 0
    )?.takeRetainedValue() as? Bool
  }

  var readiness: String {
    if let issue { return issue }
    let connected = "Power and external display connected"
    guard let lidClosed else { return connected }
    return connected + (lidClosed ? " · lid closed" : " · lid open")
  }

  var issue: String? {
    guard powered else { return "Connect your Mac to power for closed-display mode." }
    guard externalDisplay else { return "Connect an external display for closed-display mode." }
    guard thermal == .nominal || thermal == .fair else {
      return "Let your Mac cool down before using closed-display mode."
    }
    return nil
  }
}

struct PulseAwakeButton: View {
  @ObservedObject var tools: PulseTools
  let options: PulseOptions
  let toggle: () -> Void

  var body: some View {
    Button(action: toggle) {
      Label {
        if tools.paused != nil {
          Text("Paused")
        } else if let deadline = tools.deadline {
          TimelineView(.periodic(from: .now, by: 1)) { context in
            Text(Self.remaining(deadline.timeIntervalSince(context.date))).monospacedDigit()
          }
        } else {
          Text(tools.enabled ? (tools.activeClients.isEmpty ? "On" : "AI") : "Awake")
        }
      } icon: {
        Image(
          systemName: tools.paused != nil
            ? "pause.circle" : (tools.enabled ? "cup.and.saucer.fill" : "cup.and.saucer"))
      }
    }
    .foregroundStyle(tools.enabled ? Color.accentColor : .primary)
    .accessibilityLabel("Awake")
    .accessibilityValue(tools.sessionActive ? help : "Off")
    .help(help)
  }

  private var help: String {
    if let reason = tools.paused { return reason.rawValue + " Click to cancel Awake." }
    if !tools.enabled { return options.mode.rawValue + " · " + options.duration.title }
    if !tools.activeClients.isEmpty {
      return "AI activity · " + tools.activeClients.joined(separator: ", ")
    }
    if let deadline = tools.deadline {
      let prefix = tools.watchingAI ? "No AI activity · Awake until " : "Awake until "
      return prefix + deadline.formatted(date: .omitted, time: .shortened)
    }
    return "Turn off Awake"
  }

  static func remaining(_ seconds: TimeInterval) -> String {
    let left = max(0, Int(ceil(seconds)))
    if left >= 3600 { return "\(left / 3600)h \(left / 60 % 60)m" }
    return String(format: "%d:%02d", left / 60, left % 60)
  }
}
