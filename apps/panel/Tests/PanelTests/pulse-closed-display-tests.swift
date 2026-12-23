import Foundation
import IOKit.pwr_mgt
import Testing

@testable import Panel

@MainActor
struct PulseClosedDisplayTests {
  @MainActor private final class Fixture {
    var state = PulseDeskState(
      powered: true, externalDisplay: true, thermal: .nominal, battery: 75, lidClosed: false)
    var requests: [String] = []
    var releases: [IOPMAssertionID] = []

    func makeTools() -> PulseTools {
      PulseTools(
        create: { type, _ in
          self.requests.append(type as String)
          return IOPMAssertionID(self.requests.count)
        },
        release: { id in
          self.releases.append(id)
          return kIOReturnSuccess
        }, desk: { self.state })
    }
  }

  @Test func closedDisplaySessionsRequirePowerAndDisplayRegardlessOfTarget() {
    for mode in [AwakeMode.desk, .deskTasks] {
      let fixture = Fixture()
      let tools = fixture.makeTools()
      let missingPower = PulseDeskState(powered: false, externalDisplay: true, thermal: .fair)
      let missingDisplay = PulseDeskState(powered: true, externalDisplay: false, thermal: .fair)
      for state in [missingPower, missingDisplay] {
        fixture.state = state
        tools.begin(mode, duration: .eight)
        #expect(tools.error == state.issue && !tools.sessionActive)
        #expect(fixture.requests.isEmpty)
      }
      fixture.state = .init(powered: true, externalDisplay: true, thermal: .fair, lidClosed: true)
      tools.begin(mode, duration: .eight)
      let assertion = mode == .desk ? "PreventUserIdleDisplaySleep" : "PreventUserIdleSystemSleep"
      #expect(fixture.requests == [assertion])
      #expect((tools.deadline?.timeIntervalSinceNow ?? 0) > 28790)
      fixture.state = missingPower
      #expect(!tools.checkDesk() && tools.paused == .power)
      fixture.state = missingDisplay
      #expect(!tools.checkDesk() && tools.paused == .display)
      #expect(fixture.releases == [1] && fixture.requests.count == 1)
      tools.shutdown()
    }
  }

  @Test func heatWithLidClosedRequiresOpeningAndCoolingBeforeResume() {
    let fixture = Fixture()
    let tools = fixture.makeTools()
    tools.begin(.deskTasks, duration: .twelve)
    #expect(tools.awake && !tools.screen)
    fixture.state = .init(powered: true, externalDisplay: true, thermal: .serious, lidClosed: true)
    #expect(!tools.checkDesk() && tools.paused == .closedHeat)
    #expect(tools.deadline == nil && fixture.releases == [1])
    fixture.state = .init(powered: true, externalDisplay: true, thermal: .fair, lidClosed: true)
    #expect(!tools.checkDesk() && tools.paused == .closedHeat)
    fixture.state.lidClosed = nil
    #expect(!tools.checkDesk() && tools.paused == .closedHeat)
    fixture.state = .init(powered: true, externalDisplay: true, thermal: .serious, lidClosed: false)
    #expect(!tools.checkDesk() && tools.paused == .heat)
    fixture.state = .init(powered: true, externalDisplay: true, thermal: .fair, lidClosed: false)
    #expect(tools.checkDesk() && tools.awake && !tools.screen)
    #expect((tools.deadline?.timeIntervalSinceNow ?? 0) > 43190)
    tools.shutdown()
    #expect(fixture.releases == [1, 2])
  }

  @Test func readinessDescribesOnlyKnownConditionsAndPreservesDefaults() {
    let fixture = Fixture()
    #expect(fixture.state.readiness.hasSuffix("lid open"))
    fixture.state.lidClosed = true
    #expect(fixture.state.readiness.hasSuffix("lid closed"))
    fixture.state.lidClosed = nil
    #expect(!fixture.state.readiness.contains("lid"))
    #expect(AwakeDuration.eight.title == "8 hours")
    #expect(AwakeDuration.twelve.title == "12 hours")
    #expect(PulseOptions().mode == .display && PulseOptions().duration == .untilOff)
  }
}
