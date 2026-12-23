import AppKit
import IOKit.pwr_mgt
import Testing

@testable import Panel

@MainActor
struct PulseAwakeTests {
  @Test func activityNeedsRecognizedClientWithFreshCPUTime() {
    var monitor = PulseAIActivity()
    typealias Sample = PulseAIActivity.Sample
    var tasks: [Int32: Sample] = [
      10: Sample(name: "codex", start: 1, user: 300, system: 300),
      11: Sample(name: "claude", start: 1, user: 300, system: 300),
      12: Sample(name: "Claude", start: 1, user: 300, system: 300),
      13: Sample(name: "Finder", start: 1, user: 300, system: 300),
    ]
    #expect(monitor.update(tasks, tick: 1000).isEmpty)
    tasks[10] = Sample(name: "codex", start: 1, user: 320, system: 300)
    tasks[11] = Sample(name: "claude", start: 10, user: 500, system: 300)
    tasks[12] = Sample(name: "Claude", start: 1, user: 301, system: 300)
    tasks[13] = Sample(name: "Finder", start: 1, user: 1500, system: 300)
    #expect(monitor.update(tasks, tick: 2000) == ["Codex"])
    #expect(monitor.update(tasks, tick: 3000).isEmpty)
  }

  @Test func fiveQuietMinutesRestartOnlyAfterNewActivity() throws {
    var releases = [UInt32]()
    let tools = PulseTools(
      create: { _, _ in 4 },
      release: {
        releases.append($0)
        return kIOReturnSuccess
      })
    tools.begin(.system, duration: .ai)
    let deadline = try #require(tools.deadline)
    #expect((290...300).contains(deadline.timeIntervalSinceNow))
    tools.updateAI([])
    #expect(tools.deadline == deadline && tools.watchingAI)
    tools.updateAI(["Codex"])
    #expect(tools.deadline == nil && tools.activeClients == ["Codex"])
    tools.updateAI([])
    #expect(tools.deadline != nil)
    tools.shutdown()
    tools.updateAI(["Codex"])
    #expect(tools.deadline == nil && tools.activeClients.isEmpty && !tools.watchingAI)
    #expect(releases == [4])
  }

  @Test func deskRequiresPowerAndADisplayAndStopsOnOverheating() {
    @MainActor final class Desk {
      var state = PulseDeskState(powered: false, externalDisplay: true, thermal: .nominal)
    }
    let desk = Desk()
    var releases = [UInt32]()
    let tools = PulseTools(
      create: { _, _ in 5 },
      release: {
        releases.append($0)
        return kIOReturnSuccess
      }, desk: { desk.state })
    tools.begin(.desk, duration: .untilOff)
    #expect(!tools.enabled && tools.error != nil)
    desk.state = PulseDeskState(powered: true, externalDisplay: false, thermal: .nominal)
    tools.begin(.desk, duration: .hour)
    #expect(!tools.enabled && tools.deadline == nil)
    desk.state = PulseDeskState(powered: true, externalDisplay: true, thermal: .fair)
    tools.begin(.desk, duration: .hour)
    #expect(tools.screen && tools.deadline != nil)
    desk.state = PulseDeskState(powered: true, externalDisplay: true, thermal: .serious)
    #expect(!tools.checkDesk() && !tools.enabled && tools.deadline == nil)
    #expect(releases == [5])
  }

  @Test func countdownShowsHoursAndRoundsFractionalSecondsUp() {
    #expect(PulseAwakeButton.remaining(3601) == "1h 0m")
    #expect(PulseAwakeButton.remaining(120) == "2:00")
    #expect(PulseAwakeButton.remaining(0.4) == "0:01")
    #expect(PulseAwakeButton.remaining(-1) == "0:00")
  }
}
