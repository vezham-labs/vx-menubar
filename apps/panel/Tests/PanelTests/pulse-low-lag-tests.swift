import Foundation
import Testing

@testable import Panel

@MainActor @Suite struct PulseLowLagTests {
  private final class FakeSession: PulseAdminSession {
    var result: PulseAdminResult?
    var released = false
    func release() { released = true }
  }

  @MainActor private final class System {
    var wifi = true
    var awdl: Bool? = true
    var now = ContinuousClock.now
    var requests: [Bool] = []
    var session = FakeSession()

    func controller() -> PulseLowLag {
      PulseLowLag(
        wifi: { self.wifi }, awdl: { self.awdl }, clock: { self.now },
        open: { restore in
          self.requests.append(restore)
          self.session = FakeSession()
          return self.session
        })
    }

    func activate() -> PulseLowLag {
      let lag = controller()
      lag.confirm(linked: false)
      awdl = false
      lag.check()
      return lag
    }
  }

  @Test func rejectsUnavailableOrConflictingNetworkBeforeApproval() {
    let system = System()
    let lag = system.controller()
    #expect(lag.canStart(linked: false))
    lag.confirm(linked: true)
    system.wifi = false
    lag.confirm(linked: false)
    system.wifi = true
    system.awdl = nil
    lag.confirm(linked: false)
    system.awdl = false
    lag.confirm(linked: false)
    #expect(system.requests.isEmpty)
    #expect(lag.phase == .off)
  }

  @Test func cancellationAndApprovalRefusalAreNotActiveSessions() {
    let system = System()
    let lag = system.controller()
    lag.confirm(linked: false)
    #expect(lag.phase == .requesting)
    system.session.result = .declined
    lag.check()
    #expect(lag.phase == .off)
    lag.confirm(linked: false)
    lag.stop()
    #expect(system.session.released)
    lag.shutdown()
  }

  @Test func releaseRequiredForDisableSleepExitTimeoutAndNetworkChanges() {
    for reason in ["stop", "sleep", "quit", "timeout", "link", "wifi", "reactivated"] {
      let system = System()
      let lag = system.activate()
      #expect(lag.phase == .active)
      switch reason {
      case "stop": lag.stop()
      case "sleep":
        system.awdl = true
        lag.prepareForSleep()
      case "quit": lag.shutdown()
      case "timeout":
        system.now += .seconds(899)
        lag.check()
        #expect(!system.session.released)
        system.now += .seconds(1)
        lag.check()
      case "link": lag.linkChanged(true)
      case "wifi":
        system.wifi = false
        lag.check()
      default:
        system.awdl = true
        lag.check()
      }
      #expect(system.session.released)
      #expect(system.requests == [false])
      lag.shutdown()
    }
  }

  @Test func restoreIsVerifiedAndRequiresExplicitRetryAfterFailure() {
    let system = System()
    let lag = system.activate()
    lag.stop()
    system.session.result = .retry
    lag.check()
    #expect(lag.phase == .retry)
    #expect(system.requests == [false])
    lag.confirm(linked: true)
    #expect(system.requests == [false, true])
    system.awdl = true
    system.session.result = .restored
    lag.check()
    #expect(lag.phase == .off)
    lag.shutdown()
  }

  @Test func stalledStopChecksTheInterfaceBeforeOfferingRestore() {
    for up: Bool? in [true, false, nil] {
      let system = System()
      let lag = system.activate()
      lag.stop()
      system.now += .seconds(9)
      lag.check()
      #expect(lag.phase == .stopping)
      system.awdl = up
      system.now += .seconds(1)
      lag.check()
      #expect(lag.phase == (up == true ? .off : .retry))
      #expect(lag.needsRecoveryControl == (up != true))
      #expect(system.requests == [false])
      lag.shutdown()
    }
  }

  @Test func stalledRestoreReleasesItsLeaseAndRequiresANewRequest() {
    let system = System()
    let lag = system.activate()
    lag.stop()
    system.session.result = .retry
    lag.check()
    lag.confirm(linked: true)
    let stalled = system.session
    system.now += .seconds(89)
    lag.check()
    #expect(lag.phase == .restoring && !stalled.released)
    system.now += .seconds(1)
    lag.check()
    #expect(lag.phase == .retry && stalled.released)
    #expect(system.requests == [false, true])
    stalled.result = .restored
    lag.check()
    #expect(lag.phase == .retry)
    system.awdl = true
    lag.confirm(linked: true)
    #expect(lag.phase == .off && !lag.needsRecoveryControl)
    #expect(system.requests == [false, true])
    lag.shutdown()
  }

  @Test func pairingBlocksNewRequestsAndStopsARequestWaitingForApproval() {
    let system = System()
    let lag = system.controller()
    lag.linkChanged(true)
    lag.confirm(linked: false)
    #expect(system.requests.isEmpty)
    lag.linkChanged(false)
    lag.confirm(linked: false)
    #expect(lag.phase == .requesting)
    lag.linkChanged(true)
    #expect(lag.phase == .stopping && system.session.released)
    lag.shutdown()
  }

  @Test func recoveryIsReachableWithoutAStatusStream() {
    let system = System()
    let lag = system.activate()
    #expect(lag.needsRecoveryControl)
    lag.stop()
    #expect(lag.needsRecoveryControl)
    system.session.result = .retry
    lag.check()
    lag.message = nil
    #expect(lag.needsRecoveryControl)
    system.awdl = true
    lag.confirm(linked: false)
    #expect(!lag.needsRecoveryControl)
    lag.shutdown()
  }

  @Test func privilegedCommandsAreBoundedAndSetRestorationBeforePause() throws {
    let script = PulseWatchdog.command(parent: 101, lease: 202, restoreOnly: false)
    #expect(script.contains("kill -0 101 && kill -0 202"))
    #expect(script.contains("remaining=900"))
    let trap = try #require(script.range(of: "trap restore EXIT"))
    let pause = try #require(script.range(of: "/sbin/ifconfig awdl0 down"))
    let leaseCheck = try #require(script.range(of: "alive || exit 0", options: .backwards))
    #expect(leaseCheck.upperBound < trap.lowerBound)
    #expect(trap.upperBound < pause.lowerBound)
    let retry = PulseWatchdog.command(parent: 101, lease: 202, restoreOnly: true)
    #expect(!retry.contains("awdl0 down"))
    #expect(retry.contains("/sbin/ifconfig awdl0 up"))
  }
}
