import Foundation
import Testing

@testable import Panel

struct PulseNetworkTests {
  private let now = ContinuousClock.now

  private func rows(
    received: UInt64, sent: UInt64 = 0, start: UInt64 = 1
  ) -> [Int32: PulseNetworkCounter] {
    [
      1: PulseNetworkCounter(
        pid: 1, start: start, app: .init(name: "Mail"), received: received, sent: sent)
    ]
  }

  @Test func readsOnlyProcessTotalsAndHandlesPunctuation() throws {
    let csv = """
      ,bytes_out,bytes_in,
      Example, Inc.app.184,500,1000,
      invalid,bytes,0,
      No PID,1,2,
      missing.1,,2,
      invalid.2,-1,0,
      """
    let rows = try PulseNetworkCounter.parse(Data(csv.utf8)) { _, name in (1, .init(name: name)) }
    #expect(rows.count == 1)
    #expect(rows[184]?.app.name == "Example, Inc.app")
    #expect(rows[184]?.received == 1000)
    #expect(rows[184]?.sent == 500)
    #expect(throws: POSIXError.self) { try PulseNetworkCounter.parse(Data("unexpected".utf8)) }
    let command = PulseNetworkCommand.counters.arguments
    #expect(command.contains("-P") && command.contains("-n"))
    #expect(command.last == "bytes_in,bytes_out")
  }

  @Test func computesDeltasBeforeGroupingHelpersAndRanksByBothDirections() throws {
    let first = ",bytes_in,bytes_out,\nMail.17,5000,0,\nHelper.18,0,10,\nNotes.19,0,0,"
    let second = ",bytes_in,bytes_out,\nMail.17,5200,0,\nHelper.18,0,50,\nNotes.19,0,260,"
    var history = PulseNetworkHistory()
    for (index, data) in [first, second].enumerated() {
      let counters = try PulseNetworkCounter.parse(Data(data.utf8)) { pid, name in
        (1, .init(name: pid == 18 ? "Mail" : name))
      }
      history.append(counters, at: now + .seconds(index * 2))
    }
    let live = history.rows(in: .live)
    #expect(live.map(\.id.name) == ["Notes", "Mail"])
    #expect(
      live.map(\.rate) == [
        NetworkSpeed(download: 0, upload: 130),
        NetworkSpeed(download: 100, upload: 20),
      ])
  }

  @Test func differentiatesLiveAndRollingRatesIncludingIdleSamples() {
    var history = PulseNetworkHistory()
    history.append(rows(received: 100), at: now)
    #expect(!history.ready)
    history.append(rows(received: 1_700), at: now + .seconds(4))
    #expect(history.rows(in: .minute).first?.rate.download == 400)
    for second in [8, 12, 16] {
      history.append(rows(received: 1_700), at: now + .seconds(second))
    }
    #expect(history.rows(in: .live).isEmpty)
    #expect(history.rows(in: .fifteenSeconds).first?.rate.download == 80)
    #expect(history.rows(in: .minute).first?.rate.download == 100)
    for second in stride(from: 20, through: 304, by: 4) {
      history.append(rows(received: 1_700), at: now + .seconds(second))
    }
    #expect(history.rows(in: .fiveMinutes).isEmpty)
  }

  @Test func discardsRecycledCountersExitedHelpersAndSleepGaps() {
    var history = PulseNetworkHistory()
    history.append(rows(received: 10), at: now)
    history.append(rows(received: 900_000, start: 2), at: now + .seconds(1))
    history.append(rows(received: 50, start: 2), at: now + .seconds(2))
    history.append([:], at: now + .seconds(3))
    history.append(rows(received: 1_000), at: now + .seconds(4))
    #expect(history.rows(in: .minute).isEmpty)
    history.append(rows(received: 1_250), at: now + .milliseconds(4_500))
    #expect(history.rows(in: .live).first?.rate.download == 500)
    history.append(rows(received: 900_000), at: now + .seconds(90))
    #expect(!history.ready)
    #expect(history.rows(in: .fiveMinutes).isEmpty)
  }

  private static let report = Data(
    """
    {"dl_throughput": 9500000, "ul_throughput": 1500000, "base_rtt": 21.5, "responsiveness": 600}
    """.utf8)

  @Test func convertsBpsAndRPMAndRejectsInvalidReports() throws {
    let result = try PulseSpeedResult(Self.report)
    #expect(result.download == 9.5 && result.upload == 1.5)
    #expect(result.idle == 21.5 && result.loaded == 100)
    let json = String(decoding: Self.report, as: UTF8.self)
    for invalid in [
      "{}", json.replacing("600", with: "0"), json.replacing("21.5", with: "-1"),
      json.replacing("}", with: ", \"error_code\": 51}"),
    ] {
      #expect(throws: (any Error).self) { try PulseSpeedResult(Data(invalid.utf8)) }
    }
  }

  @Test @MainActor func onlyStartsOnRequestAndIgnoresCancelledCompletion() async throws {
    let test = PulseSpeedTest()
    #expect(test.state == .ready && test.job == nil)
    test.start {
      try? await Task.sleep(for: .seconds(4))
      return Self.report
    }
    let old = try #require(test.job)
    await Task.yield()
    test.start {
      Issue.record("Started a second speed test")
      return Self.report
    }
    #expect(test.job == old)
    test.cancel()
    #expect(test.state == .cancelled && test.job == nil)
    test.start { throw POSIXError(.ETIMEDOUT) }
    await test.job?.value
    await old.value
    #expect(test.state == .failed)
    test.start { Self.report }
    await test.job?.value
    let result = try PulseSpeedResult(Self.report)
    #expect(test.state == .complete(result))
    #expect(test.job == nil)
  }
}
