import AppKit
import Testing

@testable import Panel

// vx-bot/NOTE: Run only this test in its own process. The notifications should never
// reach fixtures for other tests or affect the display state of another test.
@Suite @MainActor struct BetaLifecycleTests {
  enum Failure: Error { case check(String) }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["PANEL_TEST_LIFECYCLE"] == "1"))
  func cleanPreferencesDisplaySleepAndReenumeration() async throws {
    _ = NSApplication.shared
    let domain = "app.vezham.panel.beta-test." + UUID().uuidString
    guard let defaults = UserDefaults(suiteName: domain),
      defaults.persistentDomain(forName: domain)?.isEmpty != false
    else { throw Failure.check("isolated preferences") }
    defer { defaults.removePersistentDomain(forName: domain) }
    let model = PanelModel(defaults: defaults, launch: true)
    let expected = Mirroring.displays().map(\.displayID)
    guard !expected.isEmpty, model.screens.map(\.id) == expected,
      model.link.state == .idle, model.link.peers.isEmpty, model.link.online.isEmpty,
      !model.link.allowInput, !model.link.mediaKeys, model.options.startup == .read,
      model.showNetworkSpeed, !model.clean.busy
    else { throw Failure.check("first launch") }
    print("first launch with empty preferences, no peer, media keys off, read mode")
    func settle() async throws {
      for _ in 0..<150 {
        try await Task.sleep(for: .milliseconds(100))
        if !model.probing { return }
      }
      throw Failure.check("display probe timeout")
    }
    try await settle()
    let original = model.screens
    var calibrated = Set<CGDirectDisplayID>()
    for screen in original where screen.isCombined {
      guard screen.switchPoint == 50 else { throw Failure.check("brightness default") }
      screen.setSwitchPoint(45)
      guard screen.switchPoint == 45 else { throw Failure.check("save display preference") }
      calibrated.insert(screen.id)
    }
    model.showNetworkSpeed = false
    let workspace = NSWorkspace.shared.notificationCenter
    workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
    workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
    for screen in original { screen.stop() }
    model.screens = []
    NotificationCenter.default.post(
      name: NSApplication.didChangeScreenParametersNotification, object: nil)
    try await Task.sleep(for: .milliseconds(100))
    guard model.screens.isEmpty else { throw Failure.check("refresh while asleep") }
    workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
    model.refresh()
    guard model.screens.isEmpty else { throw Failure.check("early wake") }
    workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
    try await settle()
    func checkDisplays() throws {
      guard model.screens.map(\.id) == expected,
        model.screens.allSatisfy({
          !calibrated.contains($0.id) || ($0.isCombined && $0.switchPoint == 45)
        })
      else { throw Failure.check("display identity or calibration") }
    }
    try checkDisplays()
    guard zip(original, model.screens).allSatisfy({ $0 !== $1 }) else {
      throw Failure.check("cached screens")
    }
    print(
      "simulated overlapping sleep/wake rediscovered \(expected.count) displays, restored \(calibrated.count) DDC preferences"
    )
    let afterWake = model.screens
    for screen in afterWake { screen.stop() }
    model.screens = []
    NotificationCenter.default.post(
      name: NSApplication.didChangeScreenParametersNotification, object: nil)
    try await Task.sleep(for: .milliseconds(100))
    try await settle()
    try checkDisplays()
    let secondLaunch = PanelModel(defaults: defaults, launch: true)
    guard !secondLaunch.showNetworkSpeed, secondLaunch.link.peers.isEmpty,
      secondLaunch.screens.map(\.id) == expected
    else { throw Failure.check("settings on second launch") }
    for screen in secondLaunch.screens { screen.stop() }
    print("simulated hot-plug and second launch passed")
  }
}
