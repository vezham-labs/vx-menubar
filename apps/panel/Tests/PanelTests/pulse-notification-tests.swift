import Foundation
import Testing

@testable import Panel

@MainActor
struct PulseNotificationTests {
  @MainActor private final class Session: PulseAdminSession {
    var result: PulseAdminResult?
    var released = false
    func renew() -> Bool { !released }
    func release() { released = true }
  }

  @Test func stoppingOnNetworkChangeDoesNotWaitForRadioPowerOff() {
    for active in [true, false] {
      var up = true
      var change: (@MainActor () -> Void)?
      let session = Session()
      let lag = PulseLowLag(
        wifi: { true }, awdl: { up },
        watch: { changed in
          change = changed
          return NSObject()
        }, open: { _ in session })
      lag.confirm(.pause, linked: false)
      if active { up = false }
      lag.check()
      #expect(lag.phase == (active ? .active : .requesting))
      change?()
      #expect(session.released && lag.phase == .stopping)
      up = true
      session.result = .restored
      lag.check()
      #expect(lag.phase == .off)
      lag.shutdown()
    }
  }

  @Test func unavailableWiFiMonitorDoesNotStartAnAdministratorRequest() {
    let lag = PulseLowLag(
      wifi: { true }, awdl: { true },
      watch: { _ in throw CocoaError(.featureUnsupported) },
      open: { _ in
        Issue.record("Attempted Low Lag with no Wi-Fi monitor")
        return Session()
      })
    lag.confirm(.pause, linked: false)
    #expect(lag.phase == .off && lag.message != nil)
    lag.shutdown()
  }

  @Test func matchingCameraAndMicrophoneStartsCombineWithoutMisattribution() {
    let camera = PulseNotice(kind: .camera, appID: "example.meeting")
    let audio = PulseNotice(kind: .microphone, appID: "example.meeting")
    let other = PulseNotice(kind: .microphone, appID: "example.audio")
    #expect(PulseNotice.grouped([camera]) == [camera])
    #expect(PulseNotice.grouped([audio]) == [audio])
    #expect(PulseNotice.grouped([camera, other]) == [camera, other])
    #expect(
      PulseNotice.grouped([camera, audio, other]) == [
        PulseNotice(kind: .camera, appID: "example.meeting", both: true), other,
      ])
    #expect(
      PulseNotice.grouped([.init(kind: .camera), .init(kind: .microphone)]) == [
        PulseNotice(kind: .camera, both: true)
      ])
  }

  @Test func pairedReadersRespectMuteAndAwakeIsOptInWithoutAPoller() async throws {
    let name = "PulseSessionTests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    defaults.set(["camera", "microphone"], forKey: "pulse.alerts")
    var notices: [PulseNotice] = []
    let alerts = PulseAlerts(
      defaults: defaults, access: { _, _ in true },
      sample: { kind in
        #expect(kind == .camera || kind == .microphone)
        return .recording(["example.meeting", "example.muted"])
      }, send: { notices.append($0) })
    defer { alerts.shutdown() }
    alerts.mute("example.muted", muted: true)
    alerts.start()
    alerts.awakeChanged("Paused")
    for _ in 0..<100 where notices.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
    #expect(notices == [PulseNotice(kind: .camera, appID: "example.meeting", both: true)])
    alerts.set(.awake, enabled: true)
    while alerts.checking { await Task.yield() }
    alerts.awakeChanged("Resumed")
    for _ in 0..<100 where notices.count < 2 { try await Task.sleep(for: .milliseconds(5)) }
    #expect(notices.last == PulseNotice(kind: .awake, detail: "Resumed"))
    #expect(!PulseAlert.readings.contains(.awake) && PulseAlert.awake.interval == nil)
    alerts.set(.camera, enabled: false)
    #expect(alerts.enabled == [.microphone, .awake])
  }
}
