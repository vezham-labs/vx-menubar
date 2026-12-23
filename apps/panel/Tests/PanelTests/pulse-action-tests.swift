import Carbon.HIToolbox
import Foundation
import IOKit.pwr_mgt
import Testing

@testable import Panel

@MainActor
struct PulseSessionTests {
  @MainActor private final class Fixture {
    var state = PulseDeskState(
      powered: false, externalDisplay: true, thermal: .nominal, battery: 50)
    var now = ContinuousClock.now
    var notices = [String]()
    var releases = [IOPMAssertionID]()
    var count: IOPMAssertionID = 0
    var allowRelease = true

    func tools() -> PulseTools {
      let tools = PulseTools(
        create: { _, _ in
          self.count += 1
          return self.count
        },
        release: { id in
          self.releases.append(id)
          return self.allowRelease ? kIOReturnSuccess : kIOReturnError
        }, clock: { self.now }, desk: { self.state })
      tools.onNotice = { self.notices.append($0) }
      return tools
    }
  }

  @Test func batteryPausePreservesTimerUntilPowerReturns() throws {
    let fixture = Fixture()
    let tools = fixture.tools()
    tools.begin(.system, duration: .quarter)
    fixture.now += .seconds(240)
    fixture.state.battery = 10
    #expect(!tools.checkDesk() && tools.sessionActive && !tools.enabled)
    #expect(tools.paused == .battery && tools.deadline == nil)
    fixture.now += .seconds(1200)
    fixture.state.battery = 11
    #expect(!tools.checkDesk() && fixture.releases == [1])
    #expect(fixture.notices.count == 2)
    fixture.state = .init(powered: true, externalDisplay: false, thermal: .fair, battery: 11)
    #expect(tools.checkDesk() && tools.awake && tools.paused == nil)
    let end = try #require(tools.deadline)
    #expect((658...660).contains(end.timeIntervalSinceNow))
    #expect(tools.checkDesk() && fixture.notices.count == 3)
    tools.shutdown()
    #expect(fixture.releases == [1, 2] && fixture.notices.count == 4)
  }

  @Test func deskOnlyResumesWhenAllConditionsRecover() {
    let fixture = Fixture()
    let tools = fixture.tools()
    fixture.state = .init(powered: true, externalDisplay: true, thermal: .nominal)
    tools.begin(.desk, duration: .untilOff)
    fixture.state = .init(powered: true, externalDisplay: true, thermal: .serious)
    #expect(!tools.checkDesk() && tools.paused == .heat)
    fixture.state = .init(powered: false, externalDisplay: true, thermal: .nominal)
    #expect(!tools.checkDesk() && tools.paused == .power)
    fixture.state = .init(powered: true, externalDisplay: false, thermal: .nominal)
    #expect(!tools.checkDesk() && tools.paused == .display)
    #expect(fixture.count == 1)
    fixture.state = .init(powered: true, externalDisplay: true, thermal: .fair)
    #expect(tools.checkDesk() && tools.screen && tools.deadline == nil)
    fixture.state = .init(powered: true, externalDisplay: true, thermal: .critical)
    #expect(!tools.checkDesk() && fixture.releases == [1, 2])
    tools.shutdown()
    fixture.state = .init(powered: true, externalDisplay: true, thermal: .nominal)
    #expect(!tools.checkDesk() && fixture.count == 2 && !tools.sessionActive)
  }

  @Test func failingToReleaseDoesNotClaimToHavePaused() {
    let fixture = Fixture()
    let tools = fixture.tools()
    tools.begin(.display, duration: .hour)
    fixture.allowRelease = false
    fixture.state.battery = 5
    #expect(!tools.checkDesk() && tools.enabled && tools.paused == nil && tools.error != nil)
    #expect(fixture.notices.count == 1)
    fixture.allowRelease = true
    #expect(!tools.checkDesk() && !tools.enabled && tools.paused == .battery)
    #expect(fixture.releases == [1, 1])
    tools.shutdown()
  }

  @Test func functionKeysLeaveEscapeAndModifiedShortcutsAlone() {
    for key in [kVK_Function, kVK_F1, kVK_F5, kVK_F12, kVK_F20] {
      #expect(PulseScreen.blocksFunctionKey(key, modifiers: .maskSecondaryFn))
      #expect(!PulseScreen.blocksFunctionKey(key, modifiers: .maskCommand))
    }
    #expect(!PulseScreen.blocksFunctionKey(kVK_Escape, modifiers: []))
    #expect(!PulseScreen.blocksFunctionKey(kVK_ANSI_A, modifiers: []))
  }

  @Test func diskImagesOnlyExcludesMixedDevicesAndRespectsIgnoredVolumes() {
    let disk = PulseVolume(
      url: URL(filePath: "/Volumes/Work"), device: "one", mediaID: 1,
      uuid: "a", image: false)
    let mixed = PulseVolume(
      url: URL(filePath: "/Volumes/Other"), device: "one", mediaID: 2,
      uuid: "b", image: true)
    let image = PulseVolume(
      url: URL(filePath: "/Volumes/Test"), device: "two", mediaID: 3,
      uuid: "c", image: true)
    let all = [disk, mixed, image]
    let filtered = PulseDrive.available(all, ignoring: [], imagesOnly: true)
    #expect(filtered.count == 1 && filtered.first?.volumes == [image])
    #expect(PulseDrive.available(all, ignoring: [image.exclusion], imagesOnly: true).isEmpty)
    #expect(PulseDrive.available(all, ignoring: [], imagesOnly: false).count == 2)
  }
}
