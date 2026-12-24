import Testing

@testable import Panel

struct PulseProcessRankingTests {
  private func row(
    _ pid: Int32, _ memory: UInt64, _ cpu: Double? = nil,
    power: Double? = nil, start: UInt64 = 1
  ) -> PulseProcess {
    PulseProcess(
      id: pid, name: "Task \(pid)", bytes: memory, cpu: cpu, powerScore: power, start: start)
  }

  @Test func overlapCountsOnceAndMissingScoresDoNotFillActivitySlots() {
    var ranking = PulseProcessRanking(limit: 2)
    var rows = [row(8, 50, 10), row(7, 50), row(10, 50, 0), row(11, 1, 2), row(12, 1)]
    rows[0].members = [row(8, 20, 1), row(17, 30, 9)]
    ranking.update(&rows, at: .now)
    #expect(rows.filter(\.inOverview).map(\.id) == [8, 7, 11])
    #expect(rows.flatMap(\.individualRows).count == 6)
    #expect(rows[0].bytes == 50 && rows[0].helpers == 1)
    var quiet = [row(8, 50), row(7, 50), row(10, 50, 0)]
    ranking.update(&quiet, at: .now)
    #expect(quiet.filter(\.inOverview).map(\.id) == [8, 7])
  }

  @Test func measuredZeroTiesUseDisplayedPIDAfterRecentActivity() {
    let now = ContinuousClock.now
    var ranking = PulseProcessRanking(limit: 2)
    var rows = [
      row(8, 60), row(9, 50), row(10, 1, 0.01, power: 0),
      row(11, 5, 0, power: 0), row(12, 1, 0, power: 0),
    ]
    rows[3].servicePID = 17
    ranking.update(&rows, at: now)
    #expect(rows.filter(\.inOverview).map(\.id) == [8, 9, 10, 11])

    rows[2] = row(10, 1, 0, power: 0)
    rows.reverse()
    ranking.update(&rows, at: now + .seconds(1))
    #expect(rows.filter(\.inOverview).map(\.id) == [11, 10, 9, 8])
    ranking.update(&rows, at: now + .seconds(6))
    #expect(rows.filter(\.inOverview).map(\.id) == [12, 11, 9, 8])
  }

  @Test func aQuietMemoryLeaderUsesOneActivitySlotWithoutBackfilling() {
    var ranking = PulseProcessRanking(limit: 1)
    var rows = [row(20, 30, 0, power: 0), row(19, 20, 0, power: 0)]
    ranking.update(&rows, at: .now)
    #expect(rows.filter(\.inOverview).map(\.id) == [20])
    rows[1] = row(19, 20, 0, power: 0.1)
    ranking.update(&rows, at: .now)
    #expect(rows.filter(\.inOverview).map(\.id) == [20, 19])
  }

  @Test func partialGroupsAndUnavailableRatesAreNotMeasuredZeroes() {
    var ranking = PulseProcessRanking(limit: 1)
    var rows = [
      row(8, 60), row(9, 1, 0, power: 0), row(10, 5, power: 0),
      row(11, 5, 0), row(12, 5, 0, power: 0), row(13, 5, 0, power: 0),
      row(14, 5, 0, power: 0), row(15, 5, .nan, power: 0),
    ]
    rows[4].partialPowerScore = true
    rows[5].members = [row(13, 4, 0, power: 0), row(16, 1, power: 0)]
    rows[6].memoryPending = true
    ranking.update(&rows, at: .now)
    #expect(rows.filter(\.inOverview).map(\.id) == [8, 9])
  }

  @Test func activityExpiresAndDoesNotFollowReusedPIDs() {
    let now = ContinuousClock.now
    var ranking = PulseProcessRanking(limit: 1)
    var rows = [row(8, 50), row(9, 5, power: 2), row(10, 4, .infinity, power: .nan)]
    ranking.update(&rows, at: now)
    #expect(rows.filter(\.inOverview).map(\.id) == [8, 9])
    rows[1] = row(9, 5, 0)
    ranking.update(&rows, at: now + .seconds(3))
    #expect(rows[1].inOverview)
    var reused = [row(8, 50), row(9, 5, start: 2)]
    ranking.update(&reused, at: now + .milliseconds(3500))
    #expect(!reused[1].inOverview)
    ranking.update(&rows, at: now + .seconds(6))
    #expect(!rows[1].inOverview)
  }

  @Test func aDelayedUpdateKeepsOnlyTheRankOfAnActiveTask() {
    let now = ContinuousClock.now
    var ranking = PulseProcessRanking(limit: 1)
    var rows = [row(8, 50), row(9, 5, 20)]
    ranking.update(&rows, at: now)
    rows[1] = row(9, 2, 0)
    ranking.update(&rows, at: now + .seconds(5))
    #expect(rows[1].inOverview && rows[1].cpu == 0 && rows[1].bytes == 2)
    rows.removeLast()
    ranking.update(&rows, at: now + .milliseconds(5500))
    #expect(rows.map(\.id) == [8])
  }

  @Test func sortingPinsAndInspectionRespectTheFullSample() {
    var ranking = PulseProcessRanking(limit: 1)
    var rows = [row(8, 50), row(9, 5), row(10, 3), row(11, 1)]
    ranking.update(&rows, at: .now)
    var order = PulseProcessOrder(field: .cpu)
    order.togglePin(rows[1])
    let filtered = order.visibleGroups(rows, filtered: true, selected: rows[2].identity)
    #expect(order.rows(filtered).map(\.id) == [9, 8, 10])
    let all = order.visibleGroups(rows, filtered: false, selected: nil)
    #expect(all == rows)
    #expect(order.rows(all, search: "Task 11").map(\.id) == [11])
    #expect(order.rows(all, search: "11").map(\.id) == [11])
  }
}
