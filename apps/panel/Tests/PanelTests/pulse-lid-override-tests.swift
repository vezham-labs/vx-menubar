import Foundation
import Testing

@testable import Panel

@MainActor
struct PulseLidOverrideTests {
  @MainActor private final class Session: PulseAdminSession {
    var healthy = true
    var beats = 0
    func renew() -> Bool {
      beats += 1
      return healthy && !released
    }

    var result: PulseAdminResult?
    var released = false
    func release() { released = true }
  }

  @MainActor private final class Fixture {
    let defaults = UserDefaults(suiteName: "PulseLidTests-" + UUID().uuidString)!
    var flag: Bool? = false
    var now = ContinuousClock.now
    var requests = [Bool]()
    var desk = PulseDeskState(
      powered: true, externalDisplay: false, thermal: .nominal, battery: 50, lidClosed: false)
    var session = Session()
    var failToOpen = false

    func model() -> PulseLidOverride {
      PulseLidOverride(
        defaults: defaults, state: { self.desk }, disabled: { self.flag }, clock: { self.now },
        open: { restore in
          self.requests.append(restore)
          if self.failToOpen { throw CocoaError(.featureUnsupported) }
          self.session = Session()
          return self.session
        })
    }
  }

  @Test func requiresConsentAndAHealthyPoweredLaptopWithNormalSleep() {
    let fixture = Fixture()
    let model = fixture.model()
    #expect(model.phase == .off && fixture.requests.isEmpty)
    model.confirm(restoreOnly: true)
    fixture.flag = true
    model.confirm(restoreOnly: false)
    fixture.flag = nil
    model.confirm(restoreOnly: false)
    fixture.flag = false
    fixture.desk.battery = 20
    model.confirm(restoreOnly: false)
    fixture.desk.battery = 80
    fixture.desk.lidClosed = true
    model.confirm(restoreOnly: false)
    #expect(fixture.requests.isEmpty && model.phase == .off)
  }

  @Test func returnsToNormalWhenTimePowerOrTemperatureRequiresIt() {
    for reason in 0...3 {
      let fixture = Fixture()
      let model = fixture.model()
      model.confirm(restoreOnly: false)
      #expect(model.phase == .requesting)
      fixture.flag = true
      model.check()
      fixture.desk.lidClosed = true
      model.check()
      #expect(model.phase == .active && !fixture.session.released)
      switch reason {
      case 0: fixture.now += .seconds(900)
      case 1:
        fixture.desk = .init(
          powered: false, externalDisplay: false, thermal: .nominal, battery: 80, lidClosed: true)
      case 2:
        fixture.desk = .init(
          powered: true, externalDisplay: false, thermal: .serious, battery: 80, lidClosed: true)
      default: fixture.desk.battery = 19
      }
      model.check()
      #expect(fixture.session.released && model.phase == .stopping)
      #expect(fixture.session.beats == 2)
      fixture.flag = false
      fixture.session.result = .restored
      model.check()
      #expect(model.phase == .off && fixture.requests == [false])
    }
  }

  @Test func explicitRecoverySurvivesRelaunchAndNeverReenablesOnItsOwn() {
    let fixture = Fixture()
    let model = fixture.model()
    model.confirm(restoreOnly: false)
    fixture.flag = true
    model.check()
    model.shutdown()
    #expect(fixture.session.released)
    let reopened = fixture.model()
    #expect(reopened.phase == .recovery)
    reopened.confirm(restoreOnly: false)
    #expect(fixture.requests == [false])
    reopened.confirm(restoreOnly: true)
    fixture.session.result = .retry
    reopened.check()
    #expect(reopened.phase == .recovery && fixture.requests == [false, true])
    fixture.flag = false
    reopened.confirm(restoreOnly: true)
    #expect(fixture.model().phase == .off && fixture.requests == [false, true])
  }

  @Test(arguments: [false, true])
  func failedPromptLaunchPreservesOnlyExistingRecovery(restoring: Bool) {
    let fixture = Fixture()
    if restoring {
      let previous = fixture.model()
      previous.confirm(restoreOnly: false)
      fixture.flag = true
      previous.check()
      previous.shutdown()
    }
    let model = fixture.model()
    fixture.failToOpen = true
    model.confirm(restoreOnly: restoring)
    #expect(model.phase == (restoring ? .recovery : .off))
    #expect(model.message != nil && model.deadline == nil)
    model.shutdown()
    fixture.flag = nil
    #expect(fixture.model().phase == (restoring ? .recovery : .off))
    #expect(fixture.requests == (restoring ? [false, true] : [false]))
    fixture.flag = false
    #expect(fixture.model().phase == .off)
  }

  @Test func aRestoredReplyRequiresIndependentSleepVerification() {
    for flag: Bool? in [true, nil] {
      let fixture = Fixture()
      let model = fixture.model()
      model.confirm(restoreOnly: false)
      fixture.flag = true
      model.check()
      model.stop()
      fixture.flag = flag
      fixture.session.result = .restored
      model.check()
      #expect(model.phase == .recovery && fixture.session.released)

      let reopened = fixture.model()
      #expect(reopened.phase == .recovery && fixture.requests == [false])
      reopened.confirm(restoreOnly: true)
      #expect(reopened.phase == .restoring && !fixture.session.released)
      fixture.session.result = .restored
      reopened.check()
      #expect(reopened.phase == .recovery && fixture.session.released)
      #expect(fixture.model().phase == .recovery)

      fixture.flag = false
      reopened.confirm(restoreOnly: true)
      #expect(reopened.phase == .off && fixture.requests == [false, true])
      fixture.flag = true
      #expect(fixture.model().phase == .off)
    }
  }

  @Test func aStalledHelperCannotHideRecovery() {
    let fixture = Fixture()
    let model = fixture.model()
    model.confirm(restoreOnly: false)
    fixture.flag = true
    model.check()
    model.stop()
    fixture.now += .seconds(10)
    model.check()
    #expect(model.phase == .recovery)
    #expect(fixture.model().phase == .recovery)
    model.confirm(restoreOnly: true)
    #expect(model.phase == .restoring)
    fixture.flag = nil
    fixture.now += .seconds(90)
    model.check()
    #expect(model.phase == .recovery && fixture.requests == [false, true])
    fixture.flag = false
    model.confirm(restoreOnly: true)
    #expect(model.phase == .off && fixture.requests == [false, true])
  }

  @Test func anExpiredSafetyCheckCancelsApprovalOrRestoresAnActiveSession() {
    for active in [false, true] {
      let fixture = Fixture()
      let model = fixture.model()
      model.confirm(restoreOnly: false)
      model.check()
      #expect(fixture.session.beats == 1)
      fixture.flag = active
      model.check()
      #expect(fixture.session.beats == 2)
      fixture.session.healthy = false
      model.check()
      #expect(fixture.session.released && model.phase == .stopping)
      model.check()
      #expect(fixture.session.beats == 3)
      fixture.flag = false
      fixture.session.result = .restored
      model.check()
      #expect(model.phase == .off)
    }
  }

  @Test func expiredRestoreApprovalKeepsSleepRecoveryAvailable() {
    let fixture = Fixture()
    let model = fixture.model()
    defer { model.shutdown() }
    model.confirm(restoreOnly: false)
    fixture.flag = true
    model.stop()
    fixture.session.result = .retry
    model.check()
    model.confirm(restoreOnly: true)
    model.check()
    #expect(model.phase == .restoring && fixture.session.beats == 1)
    fixture.session.healthy = false
    model.check()
    #expect(model.phase == .recovery && fixture.session.released)
    #expect(fixture.model().phase == .recovery && fixture.requests == [false, true])
    fixture.flag = false
    model.confirm(restoreOnly: true)
    #expect(model.phase == .off && fixture.requests == [false, true])
  }

  @Test func cancellationDuringAuthorizationReleasesTheLease() {
    let fixture = Fixture()
    let model = fixture.model()
    model.confirm(restoreOnly: false)
    model.stop()
    #expect(fixture.session.released)
    fixture.session.result = .declined
    model.check()
    #expect(fixture.model().phase == .off)
  }
}
