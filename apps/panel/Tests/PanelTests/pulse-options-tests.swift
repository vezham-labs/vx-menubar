import AppKit
import IOKit.pwr_mgt
import Testing

@testable import Panel

@MainActor
struct PulseOptionTests {
  @Test func awakeTimerReleasesPreviousAssertionAndCanBeCancelled() {
    var created: UInt32 = 0
    var released: [UInt32] = []
    let tools = PulseTools(
      create: { _, _ in
        created += 1
        return created
      },
      release: {
        released.append($0)
        return kIOReturnSuccess
      })
    tools.begin(.display, duration: .quarter)
    #expect(tools.screen && tools.enabled)
    #expect((tools.deadline?.timeIntervalSinceNow ?? 0) > 890)
    tools.begin(.system, duration: .untilOff)
    #expect(tools.awake && !tools.screen && tools.deadline == nil)
    #expect(released == [1])
    tools.shutdown()
    tools.shutdown()
    #expect(!tools.enabled && released == [1, 2])
  }

  @Test func failedSleepAssertionDoesNotStartTimer() {
    let tools = PulseTools(create: { _, _ in nil })
    tools.begin(.display, duration: .half)
    #expect(!tools.enabled && tools.deadline == nil && tools.error != nil)
  }

  @Test func cpuTicksNeedAValidDelta() {
    var sampler = PulseMenuSampler()
    #expect(sampler.update(busy: 10, idle: 20) == nil)
    #expect(sampler.update(busy: 20, idle: 50) == 25)
    #expect(sampler.update(busy: 20, idle: 50) == nil)
    #expect(sampler.update(busy: 0, idle: 0) == nil)
  }

  @Test func menuReadingsCanShareTwoRows() {
    let sample = PulseMenuSample(cpu: 11, memory: 67)
    let speed = NetworkSpeed(download: 500, upload: 100)
    #expect(
      NetworkSpeedDisplay.readings(sample, metrics: [.processor], speed: nil, withSpeed: false)
        .string
        == "\tCPU 11%")
    #expect(
      NetworkSpeedDisplay.readings(
        sample, metrics: [.processor, .memory], speed: speed, withSpeed: true
      ).string
        == "\tCPU 11%\t↓ 500 B/s\n\tRAM 67%\t↑ 100 B/s")
  }

  @Test func screenNotificationsOnlyEndCleaningWhenCoverageChanges() {
    let air = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let dell = CGRect(x: 1440, y: 0, width: 2560, height: 1440)
    let layout: [CGDirectDisplayID: CGRect] = [1: air, 2: dell]
    #expect(!PulseScreen.layoutChanged(from: layout, to: [2: dell, 1: air]))
    #expect(PulseScreen.layoutChanged(from: layout, to: [1: air]))
    #expect(PulseScreen.layoutChanged(from: layout, to: [1: air, 2: dell.offsetBy(dx: 0, dy: 1)]))
    #expect(PulseScreen.layoutChanged(from: layout, to: [1: air, 3: dell]))
    #expect(PulseScreen.layoutChanged(from: [:], to: [:]))
  }

  @Test func cleaningCountdownRoundsUpAndStopsAtTheDeadline() {
    let start = ContinuousClock.now
    let end = start + .seconds(CleaningDuration.minute.rawValue)
    #expect(PulseScreen.secondsLeft(until: end, now: start) == 60)
    #expect(PulseScreen.secondsLeft(until: end, now: start + .seconds(32)) == 28)
    #expect(PulseScreen.secondsLeft(until: end, now: end - .milliseconds(5)) == 1)
    #expect(PulseScreen.secondsLeft(until: end, now: end) == 0)
    #expect(PulseScreen.secondsLeft(until: end, now: end + .seconds(1)) == 0)
  }

  @Test func cleaningLeavesPowerAndPlaybackKeysAlone() {
    #expect([0, 1, 2, 3, 7, 21, 22, 23].allSatisfy(PulseScreen.blocks))
    #expect([6, 10, 16, 17, 18].allSatisfy { !PulseScreen.blocks($0) })
  }

  @Test func shortcutsAndPreferencesOperateIndependently() throws {
    let actions = ShortcutConfiguration(brightness: .off, volume: .off)
    #expect(
      ShortcutAction.allCases.filter(actions.enabled) == [.showPulse, .toggleAwake, .cleanScreen])
    var options = PulseOptions()
    options.right = .pulse
    options.duration = .two
    options.mode = .system
    let loaded = try JSONDecoder().decode(PulseOptions.self, from: JSONEncoder().encode(options))
    #expect(loaded == options)
  }
}
