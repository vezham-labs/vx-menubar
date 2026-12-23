import Foundation
import Testing

@testable import Panel

@Suite struct PulseAlertTests {
  @Test func oneShotCheckUsesLiveRulesWithoutClearingOngoingAlerts() {
    var gate = PulseAlertGate()
    let active = PulseReading.recording(["example.app"])
    #expect(gate.changes(.microphone, reading: active, muted: []).count == 1)
    #expect(
      PulseAlertCheck(.microphone, active, muted: ["example.app"]).summary == "In use · Muted")
    #expect(PulseAlertCheck(.microphone, nil, muted: []).summary == "Unavailable")
    #expect(gate.changes(.microphone, reading: nil, muted: []).isEmpty)
    #expect(gate.changes(.microphone, reading: active, muted: []).isEmpty)
    #expect(!PulseAlertCheck(.camera, .recording([]), muted: []).triggered)
    #expect(PulseAlertCheck(.camera, .recording([nil]), muted: []).triggered)
    #expect(!PulseAlertCheck(.battery, .batteries([:]), muted: []).triggered)
    #expect(PulseAlertCheck(.battery, .batteries(["A": 79, "B": 19]), muted: []).triggered)
    #expect(
      PulseAlertCheck(.disk, .disk(free: 7_400_000_000, total: 245_000_000_000), muted: [])
        .triggered)
    #expect(!PulseAlertCheck(.disk, .disk(free: 30, total: 100), muted: []).triggered)
  }

  @Test func diskMustFallBelowBothLimitsAndRecoverBeforeAnotherAlert() {
    var gate = PulseAlertGate()
    func events(_ free: Int64, _ total: Int64) -> Int {
      gate.changes(.disk, reading: .disk(free: free, total: total), muted: []).count
    }
    #expect(events(30_000_000_000, 1_000_000_000_000) == 0)
    #expect(events(10, 100) == 0)
    #expect(events(9, 100) == 1)
    #expect(events(-1, 100) == 0)
    #expect(events(0, 100) == 0)
    #expect(events(11, 100) == 0)
    #expect(events(29_999_999_999, 1_000_000_000_000) == 1)
    #expect(events(Int64.max, Int64.max) == 0)
  }

  @Test func accessoriesTriggerIndependentlyOncePerLowPeriod() {
    var gate = PulseAlertGate()
    func read(_ levels: [String: Int]?) -> [PulseNotice] {
      gate.changes(.battery, reading: levels.map(PulseReading.batteries), muted: [])
    }
    #expect(read(["Keyboard": 20, "Mouse": -1]).isEmpty)
    #expect(read(["Keyboard": 19, "Mouse": 85]).count == 1)
    #expect(read(nil).isEmpty)
    #expect(read(["Keyboard": 15, "Mouse": 0]).first?.detail == "Mouse · 0% remaining")
    #expect(read(["Keyboard": 20, "Mouse": 5]).isEmpty)
    #expect(read(["Keyboard": 12, "Mouse": 15]).count == 1)
  }

  @Test func independentStartsUnknownReadingsAndMute() {
    var gate = PulseAlertGate()
    func read(_ apps: Set<String?>?) -> [PulseNotice] {
      gate.changes(.microphone, reading: apps.map(PulseReading.recording), muted: ["example.muted"])
    }
    #expect(read(["example.a"]).first?.appID == "example.a")
    #expect(read(nil).isEmpty)
    #expect(read(["example.a", "example.muted"]).isEmpty)
    #expect(read(["example.a", "example.muted", nil]) == [PulseNotice(kind: .microphone)])
    #expect(read(["example.a", "example.muted", nil]).isEmpty)
    #expect(
      read(["example.a", "example.b"]) == [PulseNotice(kind: .microphone, appID: "example.b")])
    #expect(read([]).isEmpty)
    #expect(read([nil]) == [PulseNotice(kind: .microphone)])
    #expect(read([nil]).isEmpty)
    #expect(read([]).isEmpty)
    #expect(read(["example.a"]).count == 1)
  }

  @MainActor @Test func optInOnlyStartsTheChosenReaderAfterPermission() async throws {
    let name = "PulseAlertTests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    var prompts: [Bool] = []
    var notices: [PulseNotice] = []
    let alerts = PulseAlerts(
      defaults: defaults,
      access: { _, prompt in
        prompts.append(prompt)
        return prompts.count > 1
      },
      sample: { kind in
        #expect(kind == .camera)
        return .recording(["example.camera"])
      },
      send: { notices.append($0) })
    defer { alerts.shutdown() }
    alerts.start()
    alerts.refresh()
    #expect(prompts.isEmpty)
    alerts.set(.camera, enabled: true)
    while alerts.checking { await Task.yield() }
    #expect(alerts.blocked && alerts.enabled.isEmpty && notices.isEmpty)
    alerts.set(.camera, enabled: true)
    for _ in 0..<100 where notices.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
    #expect(notices == [PulseNotice(kind: .camera, appID: "example.camera")])
    alerts.mute("example.camera", muted: true)
    alerts.shutdown()
    alerts.start()
    while alerts.checking { await Task.yield() }
    #expect(prompts == [true, true, false])
    alerts.set(.camera, enabled: false)
    #expect(alerts.enabled.isEmpty)
    #expect(notices.count == 1)
  }
}
