import Foundation
import Testing

@testable import Panel

struct PulseCPUAdvisoryTests {
  @Test func oneNotificationPerContinuousEpisodeAndNoneForASingleCheck() {
    let start = ContinuousClock.now
    var gate = PulseAlertGate()
    func read(_ value: Double?, _ second: Int) -> [PulseNotice] {
      gate.changes(.cpu, reading: value.map { .cpu($0, at: start + .seconds(second)) }, muted: [])
    }
    for tick in stride(from: 0, to: 30, by: 2) { #expect(read(85, tick).isEmpty) }
    #expect(read(85, 30) == [PulseNotice(kind: .cpu, detail: PulseCPUAdvisory.message)])
    #expect(read(92, 32).isEmpty)
    #expect(read(84.99, 34).isEmpty)
    for tick in stride(from: 36, to: 66, by: 2) { #expect(read(100, tick).isEmpty) }
    #expect(read(95, 66).count == 1)
    let check = PulseAlertCheck(.cpu, .cpu(100, at: start), muted: [])
    #expect(!check.triggered && check.summary == "100.0% now")
  }

  @Test func gapsInvalidReadingsAndReversedTimeResetTheWarning() {
    var load = PulseCPUAdvisory()
    let start = ContinuousClock.now
    for second in 0...30 { load.append(86, at: start + .seconds(second)) }
    #expect(load.active)
    load.append(90, at: start + .seconds(40))
    #expect(!load.active)
    for second in 41...69 { load.append(90, at: start + .seconds(second)) }
    load.append(95, at: start + .seconds(68))
    load.append(90, at: start + .seconds(70))
    #expect(!load.active)
    for bad: Double? in [nil, .nan, .infinity, -1, 101] {
      for second in 0...30 { load.append(90, at: start + .seconds(second)) }
      #expect(load.active)
      load.append(bad, at: start + .seconds(31))
      #expect(!load.active)
    }
  }

  @Test func optionalCPUAlertReadsOnlyLiveTicks() async throws {
    let reader = PulseAlertReader()
    guard case .cpu(let value, _) = await reader.read(.cpu) else {
      Issue.record("CPU tick counters unavailable")
      return
    }
    #expect((0...100).contains(value))
  }
}
