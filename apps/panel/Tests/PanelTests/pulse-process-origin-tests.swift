import Foundation
import IOKit.pwr_mgt
import Testing

@testable import Panel

struct PulseProcessOriginTests {
  private typealias Relative = PulseProcessInspection.Relative

  @Test func classificationUsesExecutableEvidenceAndTheWholeChain() {
    let app = Relative(
      id: 22, name: "Terminal",
      executable: "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal")
    let shell = Relative(id: 23, name: "zsh", executable: "/bin/zsh")
    let server = Relative(id: 21, name: "sshd", executable: "/usr/sbin/sshd")
    let launchd = Relative(id: 1, name: "launchd")
    let fakeServer = Relative(id: 10, name: "sshd", executable: "/tmp/sshd")
    #expect(PulseProcessOrigin(parents: [shell, app, launchd]) == .shell("zsh"))
    #expect(PulseProcessOrigin(parents: [shell, server, launchd]) == .ssh)
    #expect(PulseProcessOrigin(parents: [app, launchd]) == .application("Terminal"))
    #expect(PulseProcessOrigin(parents: [launchd]) == .launchd)
    #expect(PulseProcessOrigin(parents: [fakeServer, launchd]) == .unknown)
    #expect(PulseProcessOrigin(parents: []) == .unknown)
  }

  @Test func sleepStatusReportsOnlyActiveSleepAssertions() {
    let mac: NSDictionary = [
      kIOPMAssertionTypeKey: kIOPMAssertPreventUserIdleSystemSleep,
      kIOPMAssertionLevelKey: kIOPMAssertionLevelOn,
    ]
    let display: NSDictionary = [
      kIOPMAssertionTypeKey: kIOPMAssertPreventUserIdleDisplaySleep,
      kIOPMAssertionLevelKey: kIOPMAssertionLevelOn,
    ]
    let off: NSDictionary = [
      kIOPMAssertionTypeKey: kIOPMAssertPreventUserIdleDisplaySleep,
      kIOPMAssertionLevelKey: kIOPMAssertionLevelOff,
    ]
    let other: NSDictionary = [
      kIOPMAssertionTypeKey: "NetworkClientActive",
      kIOPMAssertionLevelKey: kIOPMAssertionLevelOn,
    ]
    #expect(PulseSleepAssertions.active([off, other]).isEmpty)
    #expect(PulseSleepAssertions.active([mac, off]) == .system)
    #expect(PulseSleepAssertions.active([mac, mac, display]) == [.system, .display])
  }

  @Test func matchingLaunchAgentsRequireOneExactProgram() throws {
    func agent(_ properties: [String: Any]) throws -> PulseLaunchAgent {
      let data = try PropertyListSerialization.data(
        fromPropertyList: properties, format: .binary, options: 0)
      return try PropertyListDecoder().decode(PulseLaunchAgent.self, from: data)
    }
    let root = URL(fileURLWithPath: "/Applications/Test.app")
    let relative = "Contents/MacOS/Worker"
    let path = root.appending(path: relative).path
    let normal = try agent([
      "Label": "test.worker", "Program": path, "RunAtLoad": true,
      "KeepAlive": ["SuccessfulExit": false],
    ])
    let embedded = try agent(["Label": "test.embedded", "BundleProgram": relative])
    let unmatched = try agent(["Label": "test.worker", "Program": "/tmp/Worker"])
    let other = try agent(["Label": "test.worker", "ProgramArguments": [path, "ignored"]])
    #expect(normal.description == "test.worker · run at load")
    #expect(PulseLaunchAgent.match(path, candidates: [(normal, nil)])?.label == normal.label)
    #expect(PulseLaunchAgent.match(path, candidates: [(embedded, root)])?.label == embedded.label)
    #expect(PulseLaunchAgent.match(path, candidates: [(embedded, nil)]) == nil)
    #expect(PulseLaunchAgent.match(path, candidates: [(unmatched, nil), (other, nil)]) == nil)
    #expect(PulseLaunchAgent.match(path, candidates: [(normal, nil), (embedded, root)]) == nil)
  }
}
