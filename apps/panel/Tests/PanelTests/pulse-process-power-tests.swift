import Foundation
import Testing

@testable import Panel

struct PulseProcessPowerTests {
  private typealias Report = PulseProcessSystem
  private typealias Reading = PulseProcesses.Reading

  private func report(_ body: String, initial: Bool = false) throws -> Report {
    try #require(
      Report.decode(
        Data(("PID UID MEM %CPU POWER\n" + body).utf8),
        started: Date(timeIntervalSince1970: 5), includeRates: !initial, user: 501
      ) { pid in
        guard pid == 431 else { return nil }
        return .init(uid: 88, name: "WindowServer", started: 1_500_000)
      })
  }

  private func reading(
    parent: Int32 = 1, owner: uid_t = 501, began: UInt64 = 2_000_000, energy: UInt64 = 0
  ) -> Reading {
    .init(
      parent: parent, name: "Worker", start: began, bytes: 1024, user: 0, system: 0,
      energy: energy, ownerID: owner, startedMicros: began)
  }

  @Test func readOnlySystemPowerIsSeparateFromMeasuredEnergy() throws {
    let sample = try report("431 88 956M+ 59.6 59.8")
    let rows = sample.rows(excluding: [:]) { _ in sample.entries.first?.identity }
    let row = try #require(rows.first)
    #expect(row.cpu == 59.6)
    #expect(row.powerScore == 59.8)
    #expect(row.scoreText == "59.8")
    #expect(row.power == nil)
    #expect(PulseProcessControl.inspect(row) == nil)
    #expect(PulseProcess.topDrain(in: [row]) == nil)
  }

  @Test func initialAndInvalidScoresStayUnavailableWithoutLosingCPUOrMemory() throws {
    let first = try report("10 501 2M 0.0 0.0\n431 88 800M 0.0 0.0", initial: true)
    #expect(first.score(for: 10, reading: reading()) == nil)
    #expect(first.entries.first?.powerScore == nil)
    for token in ["NaN", "N/A", "-2.0", "1,5", "0.1+", "infinity", "1.2.3"] {
      let sample = try report("431 88 800M 0.1 \(token)")
      let row = try #require(sample.entries.first)
      #expect(row.powerScore == nil)
      #expect(row.cpu == 0.1)
      #expect(row.bytes == 800 * 1_048_576)
    }
  }

  @Test func userScoresRejectMissingMismatchedReusedAndExpiredIdentities() throws {
    let sample = try report("10 501 2M 0.0 0.0\n11 502 1M 0.0 18.0")
    #expect(sample.entries.isEmpty)
    #expect(sample.score(for: 10, reading: reading()) == 0)
    #expect(sample.score(for: 11, reading: reading()) == nil)
    #expect(sample.score(for: 10, reading: reading(owner: 502)) == nil)
    #expect(sample.score(for: 10, reading: reading(began: 0)) == nil)
    #expect(sample.score(for: 10, reading: reading(began: 5_000_000)) == nil)
    #expect(sample.score(for: 10, reading: reading(began: 6_000_000)) == nil)
    #expect(sample.score(for: 10, reading: reading(), now: sample.sampled + .seconds(4)) == nil)
    #expect(sample.score(for: 10, reading: reading(), now: sample.sampled - .seconds(1)) == nil)
  }

  @Test func groupedScoresSumOnceAndStayIndependentOfEnergyShares() throws {
    let sample = try report("10 501 2M 0.0 2.5\n11 501 1M 0.0 1.5\n12 501 1M 0.0 105.2")
    let apps: [Int32: String] = [10: "Editor", 12: "Browser"]
    var sampler = PulseProcesses()
    _ = sampler.sample(
      [10: reading(), 11: reading(parent: 10), 12: reading()], apps: apps, now: 10)
    let values: [Int32: Reading] = [
      10: reading(energy: 1), 11: reading(parent: 10, energy: 2), 12: reading(energy: 1),
    ]
    let rows = sampler.sample(values, apps: apps, now: 20, report: sample)
    let row = try #require(rows.first { $0.id == 10 })
    #expect(row.scoreText == "4.0")
    #expect(row.members.compactMap(\.powerScore) == [2.5, 1.5])
    #expect(row.power == 75)
    #expect(PulseProcessOrder(field: .powerScore).rows(rows).map(\.id) == [12, 10])
    #expect(PulseProcessOrder(field: .power).rows(rows).map(\.id) == [10, 12])
    #expect(PulseProcess.topDrain(in: rows)?.id == 10)
    let partial = try report("11 501 1M 0.0 1.5")
    let next = sampler.sample(values, apps: apps, now: 30, report: partial)
    #expect(next.first { $0.id == 10 }?.scoreText == "≥1.5")
    #expect(next.first { $0.id == 12 }?.scoreText == "—")
  }
}
