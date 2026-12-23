import Foundation
import Testing

@testable import Panel

struct PulseProcessActivityTests {
  private let origin = ContinuousClock.now

  private func reading(
    start: UInt64 = 10, uid: uid_t = 501, path: String = "/tmp/worker"
  ) -> PulseProcesses.Reading {
    .init(
      parent: 1, name: "Worker", start: start, bytes: 1024, user: 0, system: 0,
      ownerID: uid, executable: path)
  }

  private func process(
    _ pid: Int32 = 42, start: UInt64 = 10, cpu: Double? = 100, power: Double? = 35
  ) -> PulseProcess {
    .init(id: pid, name: "Worker", bytes: 1024, cpu: cpu, power: power, start: start)
  }

  @Test func onlyContinuousElapsedTimeQualifies() {
    var activity = PulseProcessActivity()
    var rows = [process()]
    let readings = [Int32(42): reading()]
    func sample(_ elapsed: Duration) {
      activity.update(&rows, readings: readings, at: origin + elapsed, systemSampledAt: nil)
    }
    for _ in 0..<310 { sample(.zero) }
    #expect(rows[0].cpuDuration == .zero)
    #expect(rows[0].drainDuration == .zero)
    #expect(rows[0].activitySummary == nil)
    for second in stride(from: 2, through: 28, by: 2) { sample(.seconds(second)) }
    sample(.milliseconds(29_999))
    #expect(!rows[0].sustainedDrain)
    sample(.seconds(30))
    #expect(rows[0].sustainedDrain)
    #expect(rows[0].activitySummary?.contains("measured process energy") == true)
    for second in stride(from: 32, through: 298, by: 2) { sample(.seconds(second)) }
    sample(.milliseconds(299_999))
    #expect(!rows[0].sustainedCPU)
    sample(.seconds(300))
    #expect(rows[0].sustainedCPU)
    #expect(rows[0].activitySummary?.contains("5m") == true)
    rows = [process(cpu: 99.99)]
    sample(.seconds(301))
    #expect(rows[0].cpuDuration == nil)
    #expect(rows[0].sustainedDrain)
    rows = [process(cpu: 160, power: 34.99)]
    sample(.seconds(302))
    #expect(rows[0].cpuDuration == .zero)
    #expect(rows[0].drainDuration == nil)
    rows = [process(cpu: .infinity, power: .nan)]
    sample(.seconds(303))
    #expect(rows[0].cpuDuration == nil)
    #expect(rows[0].drainDuration == nil)
  }

  @Test func missingRowsIdentityChangesAndClockGapsBreakContinuity() {
    var activity = PulseProcessActivity()
    var rows = [process()]
    func sample(_ seconds: Int, _ reading: PulseProcesses.Reading) {
      activity.update(
        &rows, readings: [42: reading], at: origin + .seconds(seconds), systemSampledAt: nil)
    }
    sample(0, reading())
    sample(1, reading())
    #expect(rows[0].cpuDuration == .seconds(1))
    sample(5, reading())
    #expect(rows[0].cpuDuration == .zero)
    sample(4, reading())
    #expect(rows[0].drainDuration == .zero)
    sample(5, reading(path: "/tmp/replaced"))
    #expect(rows[0].cpuDuration == .zero)
    sample(6, reading(uid: 502, path: "/tmp/replaced"))
    #expect(rows[0].drainDuration == .zero)
    rows = [process(start: 11)]
    sample(7, reading(start: 11, uid: 502, path: "/tmp/replaced"))
    #expect(rows[0].cpuDuration == .zero)
    sample(8, reading())
    #expect(rows[0].cpuDuration == nil)
    rows = [process()]
    sample(9, reading())
    rows = []
    sample(10, reading())
    rows = [process()]
    sample(11, reading())
    #expect(rows[0].cpuDuration == .zero)
    #expect(rows[0].drainDuration == .zero)
    rows = [process(start: 0)]
    sample(12, reading(start: 0))
    #expect(rows[0].cpuDuration == nil)
    #expect(rows[0].drainDuration == nil)
  }

  @Test func groupsNeverDonateTheirHistoryToAnIndividualPID() {
    var activity = PulseProcessActivity()
    var rows = [process(cpu: 140, power: 70)]
    rows[0].members = [process(cpu: 40, power: 30), process(43, power: 40)]
    func sample(_ seconds: Int) {
      activity.update(
        &rows, readings: [42: reading(), 43: reading(), 44: reading()],
        at: origin + .seconds(seconds), systemSampledAt: nil)
    }
    for second in 0...30 { sample(second) }
    #expect(rows[0].sustainedDrain)
    #expect(rows[0].members[0].cpuDuration == nil)
    #expect(rows[0].members[0].drainDuration == nil)
    #expect(rows[0].members[1].sustainedDrain)
    rows[0].members = [process(), process(43), process(44)]
    sample(31)
    #expect(rows[0].drainDuration == .zero)
    #expect(rows[0].members[0].drainDuration == .zero)
    #expect(rows[0].members[1].drainDuration == .seconds(31))
    #expect(rows[0].members[2].drainDuration == .zero)
  }

  @Test func repeatedProtectedSnapshotsAreReadOnlyAndDoNotAdvanceTheTimer() {
    var activity = PulseProcessActivity()
    var rows = [
      PulseProcess(
        id: 43, name: "WindowServer", bytes: 1024, cpu: 112, start: 30, category: .system,
        isSystemSnapshot: true)
    ]
    func sample(_ seconds: Int, sampled: Int) {
      activity.update(
        &rows, readings: [:], at: origin + .seconds(seconds),
        systemSampledAt: origin + .seconds(sampled))
    }
    sample(0, sampled: 0)
    sample(2, sampled: 0)
    #expect(rows[0].cpuDuration == .zero)
    sample(3, sampled: 2)
    #expect(rows[0].cpuDuration == .seconds(2))
    #expect(rows[0].drainDuration == nil)
    #expect(rows[0].explanation.contains("displays"))
    #expect(PulseProcessControl.inspect(rows[0]) == nil)
    sample(6, sampled: 2)
    #expect(rows[0].cpuDuration == nil)
    sample(7, sampled: 8)
    #expect(rows[0].cpuDuration == nil)
    let unrelated = PulseProcess(id: 44, name: "WindowServer", bytes: 1024, cpu: nil, start: 1)
    #expect(!unrelated.explanation.contains("displays"))
  }
}
