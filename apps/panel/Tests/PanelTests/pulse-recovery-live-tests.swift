import Foundation
import SwiftUI
import Testing

@testable import Panel

// Opt in on a Mac with peer-to-peer Wi-Fi up and normal sleep enabled.
// Only the pending flags and the initial unavailable readings are simulated.
@Test(.enabled(if: ProcessInfo.processInfo.environment["PANEL_TEST_RECOVERY"] == "1"))
@MainActor func pulseRecoversFromLiveMacStatusWithoutAnAdministratorRequest() throws {
  let suite = "app.vezham.panel.tests.recovery.\(UUID().uuidString)"
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let wifiKey = "panel.pulse.awdlRestorationPending"
  let sleepKey = "panel.pulse.sleepRestorationPending"

  func rejectAdmin(_ restore: Bool) throws -> any PulseAdminSession {
    Issue.record("Unexpected administrator request, restore = \(restore)")
    throw CocoaError(.featureUnsupported)
  }

  try #require(PulseWatchdog.interfaceUp == true)
  try #require(PulseLidOverride.readSleepFlag() == false)

  for initialReadAvailable in [true, false] {
    defaults.set(true, forKey: wifiKey)
    defaults.set(true, forKey: sleepKey)
    var available = initialReadAvailable
    let lag = PulseLowLag(
      defaults: defaults, wifi: { PulseWatchdog.radioOn },
      awdl: { available ? PulseWatchdog.interfaceUp : nil }, open: rejectAdmin)
    let lid = PulseLidOverride(
      defaults: defaults, disabled: { available ? PulseLidOverride.readSleepFlag() : nil },
      open: rejectAdmin)

    if !initialReadAvailable {
      try #require(lag.phase == .retry)
      try #require(lid.phase == .recovery)
      #expect(defaults.bool(forKey: wifiKey))
      #expect(defaults.bool(forKey: sleepKey))
      available = true
      lag.confirm(.restore, linked: true)
      #expect(defaults.bool(forKey: sleepKey))
      lid.confirm(restoreOnly: true)
    }

    #expect(lag.phase == .off)
    #expect(lid.phase == .off)
    #expect(defaults.object(forKey: wifiKey) == nil)
    #expect(defaults.object(forKey: sleepKey) == nil)
  }
}

@Test @MainActor func publicPulseControlsOnlyShowPendingRecovery() throws {
  let suite = "app.vezham.panel.tests.beta.\(UUID().uuidString)"
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  func rejectAdmin(_ restore: Bool) throws -> any PulseAdminSession {
    Issue.record("Displaying recovery requested administrator access")
    throw CocoaError(.featureUnsupported)
  }
  for pending in [false, true] {
    defaults.set(pending, forKey: "panel.pulse.awdlRestorationPending")
    defaults.set(pending, forKey: "panel.pulse.sleepRestorationPending")
    let lag = PulseLowLag(defaults: defaults, wifi: { true }, awdl: { false }, open: rejectAdmin)
    let lid = PulseLidOverride(defaults: defaults, disabled: { true }, open: rejectAdmin)
    let wifiRow = NSHostingView(rootView: PulseLowLagRecovery(lag: lag, linked: false))
    let sleepRow = NSHostingView(rootView: PulseLidControl(session: lid))
    #expect((wifiRow.fittingSize.height > 0) == pending)
    #expect((sleepRow.fittingSize.height > 0) == pending)
  }
}
