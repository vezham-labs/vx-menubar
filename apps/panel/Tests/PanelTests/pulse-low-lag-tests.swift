import Foundation
import Testing

@testable import Panel

@MainActor @Suite struct PulseLowLagTests {
  private final class FakeSession: PulseAdminSession {
    var result: PulseAdminResult?
    var released = false
    var healthy = true
    var beats = 0

    func renew() -> Bool {
      beats += 1
      return healthy && !released
    }

    func release() { released = true }
  }

  @MainActor private final class System {
    var wifi = true
    var awdl: Bool? = true
    var now = ContinuousClock.now
    var requests: [Bool] = []
    var session = FakeSession()
    var failToOpen = false

    func controller(defaults: UserDefaults? = nil) -> PulseLowLag {
      PulseLowLag(
        defaults: defaults,
        wifi: { self.wifi }, awdl: { self.awdl }, clock: { self.now },
        open: { restore in
          self.requests.append(restore)
          if self.failToOpen { throw CocoaError(.featureUnsupported) }
          self.session = FakeSession()
          return self.session
        })
    }

    func activate(defaults: UserDefaults? = nil) -> PulseLowLag {
      let lag = controller(defaults: defaults)
      lag.confirm(.pause, linked: false)
      awdl = false
      lag.check()
      return lag
    }
  }

  @Test func rejectsUnavailableOrConflictingNetworkBeforeApproval() {
    let system = System()
    let lag = system.controller()
    #expect(lag.canStart(linked: false))
    lag.confirm(.pause, linked: true)
    system.wifi = false
    lag.confirm(.pause, linked: false)
    system.wifi = true
    system.awdl = nil
    lag.confirm(.pause, linked: false)
    system.awdl = false
    lag.confirm(.pause, linked: false)
    #expect(system.requests.isEmpty)
    #expect(lag.phase == .off)
  }

  @Test func aStaleConfirmationCannotReverseTheRequestedOperation() {
    let system = System()
    let lag = system.activate()
    lag.stop()
    system.session.result = .retry
    lag.check()
    #expect(lag.phase == .retry)

    lag.confirm(.pause, linked: false)
    #expect(lag.phase == .retry && system.requests == [false])

    lag.confirm(.restore, linked: false)
    #expect(lag.phase == .restoring)
    system.awdl = true
    system.session.result = .restored
    lag.check()
    #expect(lag.phase == .off)

    lag.confirm(.restore, linked: false)
    #expect(lag.phase == .off && system.requests == [false, true])
    lag.shutdown()
  }

  @Test func cancellationAndApprovalRefusalAreNotActiveSessions() {
    let system = System()
    let lag = system.controller()
    lag.confirm(.pause, linked: false)
    #expect(lag.phase == .requesting)
    system.session.result = .declined
    lag.check()
    #expect(lag.phase == .off)
    lag.confirm(.pause, linked: false)
    lag.stop()
    #expect(system.session.released)
    lag.shutdown()
  }

  @Test func missingOrUnexpectedReplyBeforeFirstPollKeepsRestoreAvailable() {
    for reply: Data? in [nil, Data(), Data("unknown".utf8)] {
      let system = System()
      let lag = system.controller()
      lag.confirm(.pause, linked: false)
      system.awdl = false
      system.session.result = PulseWatchdog.decodeResult(reply)
      lag.check()
      #expect(system.session.released && lag.phase == .retry)
      #expect(system.requests == [false])
      lag.shutdown()
    }
  }

  @Test func unrelatedInterfaceChangesNeverStartRecoveryAfterRefusal() throws {
    let name = "PulseLowLagTests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let system = System()
    system.awdl = false
    let lag = system.controller(defaults: defaults)
    lag.confirm(.pause, linked: false)
    #expect(lag.phase == .off && system.requests.isEmpty)
    system.awdl = true
    lag.confirm(.pause, linked: false)
    system.awdl = false
    lag.check()
    system.session.result = PulseWatchdog.decodeResult(Data("declined\n".utf8))
    lag.check()
    #expect(lag.phase == .off)
    lag.shutdown()
    #expect(system.controller(defaults: defaults).phase == .off)
    #expect(system.requests == [false])
  }

  @Test func interruptedPauseOffersOnlyExplicitRecoveryAfterRelaunch() throws {
    let name = "PulseLowLagTests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let system = System()
    let lag = system.controller(defaults: defaults)
    lag.confirm(.pause, linked: false)
    system.awdl = false
    lag.shutdown()
    let reopened = system.controller(defaults: defaults)
    #expect(reopened.phase == .retry && reopened.needsRecoveryControl)
    #expect(system.requests == [false])
    reopened.confirm(.restore, linked: true)
    #expect(system.requests == [false, true])
    system.session.result = .declined
    reopened.check()
    #expect(reopened.phase == .retry)
    reopened.shutdown()
    system.awdl = nil
    #expect(system.controller(defaults: defaults).phase == .retry)
    system.awdl = true
    #expect(system.controller(defaults: defaults).phase == .off)
    system.awdl = false
    #expect(system.controller(defaults: defaults).phase == .off)
    #expect(system.requests == [false, true])
  }

  @Test(arguments: [false, true])
  func failedAdministratorLaunchPreservesOnlyExistingRecovery(restoring: Bool) throws {
    let name = "PulseLowLagTests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let system = System()
    if restoring { system.activate(defaults: defaults).shutdown() }
    let lag = system.controller(defaults: defaults)
    system.failToOpen = true
    lag.confirm(restoring ? .restore : .pause, linked: false)
    #expect(lag.phase == (restoring ? .retry : .off))
    #expect(lag.message != nil)
    lag.shutdown()
    system.awdl = false
    let reopened = system.controller(defaults: defaults)
    #expect(reopened.phase == (restoring ? .retry : .off))
    #expect(reopened.needsRecoveryControl == restoring)
    #expect(system.requests == (restoring ? [false, true] : [false]))
  }

  @Test func restoredReplyRequiresIndependentConfirmationBeforeClearingRecovery() throws {
    for up: Bool? in [false, nil] {
      let name = "PulseLowLagTests." + UUID().uuidString
      let defaults = try #require(UserDefaults(suiteName: name))
      defer { defaults.removePersistentDomain(forName: name) }
      let system = System()
      let lag = system.activate(defaults: defaults)
      lag.stop()
      system.awdl = up
      system.session.result = .restored
      lag.check()
      #expect(lag.phase == .retry)
      lag.confirm(.restore, linked: false)
      #expect(lag.phase == .restoring)
      system.session.result = .restored
      lag.check()
      #expect(lag.phase == .retry && system.session.released)
      lag.shutdown()
      #expect(system.controller(defaults: defaults).phase == .retry)
      #expect(system.requests == [false, true])
    }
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

  @Test(arguments: [false, true])
  func aLostHeartbeatStopsApprovalOrActiveLowLag(active: Bool) {
    let system = System()
    let lag = system.controller()
    defer { lag.shutdown() }
    lag.confirm(.pause, linked: false)
    lag.check()
    #expect(lag.phase == .requesting && system.session.beats == 1)
    if active { system.awdl = false }
    lag.check()
    #expect(lag.phase == (active ? .active : .requesting) && system.session.beats == 2)
    system.session.healthy = false
    lag.check()
    #expect(lag.phase == .stopping && system.session.released)
    lag.check()
    #expect(lag.phase == .stopping && system.session.beats == 3)
    system.now += .seconds(10)
    lag.check()
    #expect(lag.phase == (active ? .retry : .off))
    #expect(system.requests == [false])
  }

  @Test func expiredRestoreApprovalKeepsLowLagRecoveryAvailable() {
    let system = System()
    let lag = system.activate()
    defer { lag.shutdown() }
    lag.stop()
    system.session.result = .retry
    lag.check()
    lag.confirm(.restore, linked: false)
    lag.check()
    #expect(lag.phase == .restoring && system.session.beats == 1)
    system.session.healthy = false
    lag.check()
    #expect(lag.phase == .retry && system.session.released)
    #expect(system.requests == [false, true])
  }

  @Test func restoreIsVerifiedAndRequiresExplicitRetryAfterFailure() {
    let system = System()
    let lag = system.activate()
    lag.stop()
    system.session.result = .retry
    lag.check()
    #expect(lag.phase == .retry)
    #expect(system.requests == [false])
    lag.confirm(.restore, linked: true)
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

  @Test func stalledRestoreReleasesItsLeaseAndRequiresANewRequestAfterRelaunch() throws {
    let name = "PulseLowLagTests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let system = System()
    let lag = system.activate(defaults: defaults)
    lag.stop()
    system.session.result = .retry
    lag.check()
    lag.confirm(.restore, linked: true)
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
    lag.shutdown()
    let reopened = system.controller(defaults: defaults)
    #expect(reopened.phase == .retry && reopened.needsRecoveryControl)
    #expect(system.requests == [false, true])
    system.awdl = true
    reopened.confirm(.restore, linked: true)
    #expect(reopened.phase == .off && !reopened.needsRecoveryControl)
    system.awdl = false
    #expect(system.controller(defaults: defaults).phase == .off)
    #expect(system.requests == [false, true])
    reopened.shutdown()
  }

  @Test func pairingBlocksNewRequestsAndStopsARequestWaitingForApproval() {
    let system = System()
    let lag = system.controller()
    lag.linkChanged(true)
    lag.confirm(.pause, linked: false)
    #expect(system.requests.isEmpty)
    lag.linkChanged(false)
    lag.confirm(.pause, linked: false)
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
    lag.confirm(.restore, linked: false)
    #expect(!lag.needsRecoveryControl)
    lag.shutdown()
  }

  @Test func privilegedCommandsAreBoundedAndSetRestorationBeforePause() throws {
    let script = PulseWatchdog.command(parent: 101, lease: 202, restoreOnly: false)
    #if DEBUG
      #expect(script.contains("kill -0 101 && kill -0 202"))
      #expect(script.contains("remaining=900"))
      let trap = try #require(script.range(of: "trap restore EXIT"))
      let pause = try #require(script.range(of: "/sbin/ifconfig awdl0 down"))
      let leaseCheck = try #require(script.range(of: "alive ||", options: .backwards))
      #expect(leaseCheck.upperBound < trap.lowerBound)
      #expect(trap.upperBound < pause.lowerBound)
    #else
      #expect(script == "printf declined")
    #endif
    let retry = PulseWatchdog.command(parent: 101, lease: 202, restoreOnly: true)
    #expect(!retry.contains("awdl0 down"))
    #expect(retry.contains("/sbin/ifconfig awdl0 up"))
  }
}
