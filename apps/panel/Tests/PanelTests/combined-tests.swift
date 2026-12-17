import AppKit
import Testing

@testable import DisplayKit
@testable import Panel

@MainActor
private final class MonitorSimulation: MonitorWriter {
  enum Step: Equatable {
    case hardware(UInt16)
    case gamma(Float)
  }

  var expectedControl = Control.brightness
  var steps: [Step] = []
  var reject = false
  var table = GammaTable(red: [0, 1], green: [0, 1], blue: [0, 1])

  func set(_ id: UInt32, control: Control, value: UInt16) async -> Bool {
    #expect(id == kCGNullDirectDisplay && control == expectedControl)
    steps.append(.hardware(value))
    return !reject
  }

  func makeScreen(defaults: UserDefaults) throws -> Screen {
    let gamma = GammaDimming(
      read: { self.table },
      write: { value in
        self.steps.append(.gamma(value.red[1]))
        self.table = value
        return true
      })
    let host = try #require(NSScreen.main)
    // vx-bot/NOTE: Use a null display ID and in-memory outputs. Never write to the test Mac.
    let identity = ScreenIdentity(id: kCGNullDirectDisplay, name: "Test monitor", serial: 42)
    let display = Screen(
      screen: host, hardware: self, gamma: gamma,
      identity: identity,
      preference: BrightnessPreference(
        identity: identity, vendor: 10, model: 20, defaults: defaults),
      builtIn: false, appleLevel: nil, mirrored: false, groupID: identity.id,
      resolution: "2560 × 1440")
    display.configure([.brightness: Level(current: 80, maximum: 100)])
    try #require(display.isCombined && display.mode == .ddc)
    display.smoothBrightness = false
    return display
  }

  func adjust(_ screen: Screen, to target: Double) async throws {
    steps = []
    screen.change(.brightness, target)
    try await waitForWrites(screen)
  }

  func waitForWrites(_ screen: Screen) async throws {
    let deadline = ContinuousClock.now + .seconds(2)
    while screen.hasPending && ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(5))
    }
    try #require(!screen.hasPending)
    #expect(!screen.usingOverlay)
  }
}

extension PanelWindowTests {
  @Test(arguments: [Control.brightness, .contrast, .volume])
  func displayMenusStayEnabledDuringSliderWrites(control: Control) async throws {
    _ = NSApplication.shared
    let suite = "app.vezham.panel.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let monitor = MonitorSimulation()
    monitor.expectedControl = control
    let screen = try monitor.makeScreen(defaults: defaults)
    defer { screen.stop() }

    screen.applyCalibration(screen.ddc)
    #expect(screen.isConfiguring && screen.hasPending)
    let level = Level(current: 80, maximum: 100)
    screen.configure([.brightness: level, .contrast: level, .volume: level])
    #expect(!screen.isConfiguring && !screen.hasPending)
    for value in [0.7, 0.6, 0.8] {
      screen.change(control, value)
      #expect(screen.hasPending && !screen.isConfiguring)
      screen.setSwitchPoint(0)
      #expect(screen.switchPoint == BrightnessScale.defaultPercent)
      try await monitor.waitForWrites(screen)
      #expect(!screen.isConfiguring)
    }
    #expect(monitor.steps.count == 3)
  }

  @Test(arguments: [50, 75])
  func combinedBrightnessOrdersWritesAndRecovers(percent: Int) async throws {
    _ = NSApplication.shared
    let suite = "app.vezham.panel.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let monitor = MonitorSimulation()
    let screen = try monitor.makeScreen(defaults: defaults)
    defer { screen.stop() }
    screen.setSwitchPoint(percent)
    let boundary = Double(percent) / 100
    let dim = boundary / 2
    let high = boundary + (1 - boundary) * 0.8
    try await monitor.adjust(screen, to: dim)
    #expect(monitor.steps == [.hardware(0), .gamma(0.575)])
    #expect(screen.softwareLevel == 0.5)
    monitor.reject = true
    try await monitor.adjust(screen, to: high)
    #expect(monitor.steps == [.gamma(1), .hardware(80), .gamma(0.575)])
    #expect(screen.values[.brightness] == dim)
    #expect(screen.problem != nil)
    monitor.reject = false
    try await monitor.adjust(screen, to: high)
    #expect(monitor.steps == [.gamma(1), .hardware(80)])
    #expect(screen.problem == nil && screen.softwareLevel == 1)
    screen.smoothBrightness = true
    try await monitor.adjust(screen, to: dim)
    #expect(monitor.steps.contains(.hardware(0)))
    #expect(monitor.steps.last == .gamma(0.575))
    try await monitor.adjust(screen, to: high)
    #expect(monitor.steps.contains(.gamma(1)))
    #expect(monitor.steps.last == .hardware(80))
  }
}
