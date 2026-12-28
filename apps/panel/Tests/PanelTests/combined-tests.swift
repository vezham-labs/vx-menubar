import AppKit
import Testing

@testable import DisplayKit
@testable import Panel

@MainActor
private final class MonitorSimulation: MonitorWriter {
  enum Step: Equatable {
    case hardware(UInt16)
    case command(Control, UInt16)
    case gamma(Float)
  }

  var expectedControl: Control? = .brightness
  var rejectedControl: Control?
  var onRejection: (() -> Void)?
  var steps: [Step] = []
  var reject = false
  var table = GammaTable(red: [0, 1], green: [0, 1], blue: [0, 1])

  func set(_ id: UInt32, control: Control, value: UInt16) async -> Bool {
    #expect(id == kCGNullDirectDisplay)
    if let expectedControl {
      #expect(control == expectedControl)
      steps.append(.hardware(value))
    } else {
      steps.append(.command(control, value))
    }
    guard !reject && control != rejectedControl else {
      let action = onRejection
      onRejection = nil
      action?()
      return false
    }
    return true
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
  @Test(arguments: [Control.mute, .volume, .brightness], [false, true])
  func latestRequestSurvivesAnEarlierMonitorFailure(next: Control, failAgain: Bool) async throws {
    _ = NSApplication.shared
    let suite = "app.vezham.panel.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let monitor = MonitorSimulation()
    monitor.expectedControl = nil
    let screen = try monitor.makeScreen(defaults: defaults)
    defer { screen.stop() }
    screen.configure([
      .brightness: Level(current: 80, maximum: 100),
      .volume: Level(current: 100, maximum: 100),
      .mute: Level(current: 2, maximum: 2),
    ])
    // vx-bot/NOTE: A new drag or mute arrives while the first DDC command awaits a reply.
    let initial: Control = next == .brightness ? .brightness : .volume
    monitor.rejectedControl = initial
    monitor.onRejection = {
      monitor.rejectedControl = failAgain ? next : nil
      screen.change(next, next == .mute ? 1 : 0.5)
    }
    screen.change(initial, next == .brightness ? 0.625 : 0.25)
    try await monitor.waitForWrites(screen)
    if failAgain {
      #expect(monitor.steps.count == 2)
      #expect(screen.problem != nil)
      #expect(screen.values[.brightness] == 0.9)
      #expect(screen.values[.mute] == 0 && screen.values[.volume] == 1)
      return
    }
    #expect(screen.problem == nil)
    if next == .mute {
      #expect(monitor.steps == [.command(.volume, 25), .command(.mute, 1), .command(.volume, 25)])
      #expect(screen.values[.mute] == 1 && screen.values[.volume] == 0)
    } else {
      let raw: UInt16 = next == .brightness ? 0 : 50
      #expect(monitor.steps == [.command(initial, 25), .command(next, raw)])
      #expect(screen.values[next] == 0.5)
    }
  }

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

  @Test(arguments: [false, true], [false, true])
  func fineVolumeSurvivesReadbackAndMute(curved: Bool, nativeMute: Bool) async throws {
    _ = NSApplication.shared
    let suite = "app.vezham.panel.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let monitor = MonitorSimulation()
    monitor.expectedControl = .volume
    let screen = try monitor.makeScreen(defaults: defaults)
    defer { screen.stop() }

    var profile = DDCControlSettings()
    if curved { profile.curve = 2 }
    let volume = try #require(
      Level(current: 0, reportedMaximum: curved ? 100 : 16, control: .volume, profile: profile))
    var levels: [Control: Level] = [.brightness: Level(current: 80, maximum: 100), .volume: volume]
    if nativeMute { levels[.mute] = Level(current: 2, maximum: 2) }
    screen.configure(levels)
    let fineStep = 1.0 / 64
    #expect(volume.scaled(fineStep) == 0)
    screen.change(.volume, fineStep)
    try await monitor.waitForWrites(screen)
    let sent = try #require(screen.reading(.volume))
    #expect(sent.current == 1)
    levels[.volume] = sent
    screen.configure(levels)
    let audible = try #require(screen.values[.volume])
    #expect(abs(audible - (curved ? 0.1 : 1.0 / 16)) < 1e-9)
    #expect(screen.values[.mute] == 0)

    monitor.expectedControl = nativeMute ? .mute : .volume
    screen.change(.mute, 1)
    try await monitor.waitForWrites(screen)
    screen.change(.mute, 0)
    try await monitor.waitForWrites(screen)
    #expect(screen.values[.volume] == audible)
    screen.change(.volume, 0)
    try await monitor.waitForWrites(screen)
    #expect(screen.values[.mute] == 1)
    if nativeMute {
      #expect(monitor.steps == [.hardware(1), .hardware(1), .hardware(2), .hardware(1)])
    } else {
      #expect(monitor.steps == [.hardware(1), .hardware(0), .hardware(1), .hardware(0)])
    }
  }

  @Test
  func contrastPreservesMuteAndVolumeRoundsBeforeUnmuting() async throws {
    _ = NSApplication.shared
    let suite = "app.vezham.panel.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let monitor = MonitorSimulation()
    monitor.expectedControl = nil
    let screen = try monitor.makeScreen(defaults: defaults)
    defer { screen.stop() }
    screen.configure([
      .brightness: Level(current: 28, maximum: 100),
      .contrast: Level(current: 58, maximum: 100),
      .volume: Level(current: 100, maximum: 100),
      .mute: Level(current: 1, maximum: 2),
    ])

    screen.change(.contrast, 0.265)
    try await monitor.waitForWrites(screen)
    #expect(monitor.steps == [.command(.contrast, 26)])
    #expect(screen.values[.mute] == 1)
    screen.change(.volume, 0.145)
    try await monitor.waitForWrites(screen)
    #expect(monitor.steps == [.command(.contrast, 26), .command(.volume, 15), .command(.mute, 2)])
  }

  @Test(arguments: [Control.volume, .mute])
  func nativeMuteRecoversFailedWritesAndRestoresSavedVolume(rejected: Control) async throws {
    _ = NSApplication.shared
    let suite = "app.vezham.panel.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let monitor = MonitorSimulation()
    monitor.expectedControl = nil
    var levels: [Control: Level] = [
      .brightness: Level(current: 28, maximum: 100),
      .contrast: Level(current: 58, maximum: 100),
      .volume: Level(current: 100, maximum: 100),
      .mute: Level(current: 1, maximum: 2),
    ]
    let screen = try monitor.makeScreen(defaults: defaults)
    screen.configure(levels)
    try #require(screen.values[.volume] == 0 && screen.values[.mute] == 1)

    monitor.rejectedControl = rejected
    screen.change(.volume, 0.25)
    try await monitor.waitForWrites(screen)
    let volume = MonitorSimulation.Step.command(.volume, 25)
    let unmute = MonitorSimulation.Step.command(.mute, 2)
    #expect(monitor.steps == (rejected == .volume ? [volume] : [volume, unmute]))
    #expect(screen.problem != nil)
    #expect(screen.reading(.volume)?.current == (rejected == .volume ? 100 : 25))
    #expect(screen.values[.volume] == 0 && screen.values[.mute] == 1)

    monitor.steps = []
    monitor.rejectedControl = nil
    screen.change(.volume, 0.25)
    try await monitor.waitForWrites(screen)
    #expect(monitor.steps == (rejected == .volume ? [volume, unmute] : [unmute]))
    #expect(screen.problem == nil)
    #expect(screen.values[.volume] == 0.25 && screen.values[.mute] == 0)
    screen.change(.mute, 1)
    try await monitor.waitForWrites(screen)
    screen.stop()

    // vx-bot/NOTE: A monitor can reset to full volume without mute while Panel is closed.
    monitor.steps = []
    let relaunched = try monitor.makeScreen(defaults: defaults)
    defer { relaunched.stop() }
    levels[.mute] = Level(current: 2, maximum: 2)
    relaunched.configure(levels)
    relaunched.restoreLevels(includeVolume: false)
    try await monitor.waitForWrites(relaunched)
    #expect(monitor.steps.isEmpty && relaunched.values[.volume] == 1)
    relaunched.restoreLevels(includeVolume: true)
    try await monitor.waitForWrites(relaunched)
    #expect(monitor.steps == [.command(.mute, 1), volume])
    #expect(relaunched.values[.volume] == 0 && relaunched.values[.mute] == 1)
    #expect(relaunched.reading(.volume)?.current == 25)

    relaunched.change(.mute, 0)
    try await monitor.waitForWrites(relaunched)
    #expect(monitor.steps == [.command(.mute, 1), volume, unmute])
    #expect(relaunched.values[.volume] == 0.25 && relaunched.values[.mute] == 0)
  }

  @Test(arguments: [false, true])
  func volumeOnlyMuteIgnoresRejectedLevels(muteCommandEnabled: Bool) async throws {
    _ = NSApplication.shared
    let suite = "app.vezham.panel.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let monitor = MonitorSimulation()
    monitor.expectedControl = .volume
    let screen = try monitor.makeScreen(defaults: defaults)
    defer { screen.stop() }

    var settings = screen.ddc
    settings[.mute].enabled = muteCommandEnabled
    screen.applyCalibration(settings)
    screen.configure([
      .brightness: Level(current: 80, maximum: 100), .volume: Level(current: 43, maximum: 100),
    ])
    try #require(screen.values[.mute] == 0)
    screen.change(.mute, 1)
    try await monitor.waitForWrites(screen)
    #expect(monitor.steps == [.hardware(0)])

    monitor.reject = true
    screen.change(.volume, 1)
    try await monitor.waitForWrites(screen)
    #expect(screen.problem != nil)
    #expect(screen.values[.volume] == 0 && screen.values[.mute] == 1)

    monitor.reject = false
    screen.change(.mute, 0)
    try await monitor.waitForWrites(screen)
    #expect(monitor.steps == [.hardware(0), .hardware(100), .hardware(43)])
    #expect(screen.problem == nil)
    #expect(screen.values[.volume] == 0.43 && screen.values[.mute] == 0)
  }

  @Test
  func volumeFloorPreservesCalibrationAndContrast() async throws {
    _ = NSApplication.shared
    let suite = "app.vezham.panel.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let monitor = MonitorSimulation()
    monitor.expectedControl = .volume
    let screen = try monitor.makeScreen(defaults: defaults)
    defer { screen.stop() }

    let brightness = Level(current: 80, maximum: 100)
    var custom = DDCControlSettings()
    custom.minimum = 5
    let limited = try #require(
      Level(current: 12, reportedMaximum: 16, control: .volume, profile: custom))
    screen.configure([
      .brightness: brightness, .volume: limited, .contrast: Level(current: 8, maximum: 16),
    ])
    #expect(screen.values[.mute] == nil)
    screen.change(.volume, 1.0 / 64)
    try await monitor.waitForWrites(screen)
    monitor.expectedControl = .contrast
    screen.change(.contrast, 1.0 / 64)
    try await monitor.waitForWrites(screen)

    var reversed = DDCControlSettings()
    reversed.inverted = true
    let inverted = try #require(
      Level(current: 8, reportedMaximum: 16, control: .volume, profile: reversed))
    monitor.expectedControl = .volume
    screen.configure([.brightness: brightness, .volume: inverted])
    #expect(screen.values[.mute] == nil)
    screen.change(.volume, 1)
    try await monitor.waitForWrites(screen)
    screen.change(.volume, 0)
    try await monitor.waitForWrites(screen)
    #expect(monitor.steps == [.hardware(5), .hardware(0), .hardware(0), .hardware(16)])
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
