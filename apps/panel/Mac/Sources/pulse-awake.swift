import IOKit.ps
import SwiftUI

struct PulseDeskState: Equatable {
  let powered: Bool
  let externalDisplay: Bool
  let thermal: ProcessInfo.ThermalState

  @MainActor static func current() -> Self {
    let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue()
    let source = info.flatMap {
      IOPSGetProvidingPowerSourceType($0)?.takeUnretainedValue() as String?
    }
    let external = NSScreen.screens.contains { screen in
      guard
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
      else {
        return false
      }
      return CGDisplayIsBuiltin(number.uint32Value) == 0
    }
    return Self(
      powered: source == kIOPSACPowerValue, externalDisplay: external,
      thermal: ProcessInfo.processInfo.thermalState)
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
        if let deadline = tools.deadline {
          TimelineView(.periodic(from: .now, by: 1)) { context in
            Text(Self.remaining(deadline.timeIntervalSince(context.date))).monospacedDigit()
          }
        } else {
          Text(tools.enabled ? (tools.activeClients.isEmpty ? "On" : "AI") : "Awake")
        }
      } icon: {
        Image(systemName: tools.enabled ? "cup.and.saucer.fill" : "cup.and.saucer")
      }
    }
    .foregroundStyle(tools.enabled ? Color.accentColor : .primary)
    .accessibilityLabel("Awake")
    .accessibilityValue(tools.enabled ? help : "Off")
    .help(help)
  }

  private var help: String {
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
