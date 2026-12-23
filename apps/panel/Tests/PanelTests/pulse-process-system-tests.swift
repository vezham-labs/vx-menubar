import Foundation
import Testing

@testable import Panel

struct PulseProcessSystemTests {
  private typealias Sample = PulseProcessSystem
  private let task = Sample.Identity(uid: 88, name: "WindowServer", started: 1_234_567)

  private func decode(_ body: String) throws -> Sample {
    try #require(
      Sample.decode(
        Data(("Processes: 685 total\nPID UID    MEM\n" + body).utf8),
        started: Date(timeIntervalSince1970: 20)
      ) { _ in task })
  }

  @Test func numericReportsOnlySupplementProtectedRowsWithKnownMemory() throws {
    let sample = try decode(
      """
      431 88 844M
      431 88 900M
      452 88 1.25G
      454 88 48K
      455 88 N/A
      457 88 NaNM
      458 88 -2G
      459 88 24M extra
      460 88 0B
      0 88 53M
      1 88 2M
      461 501 7G
      462 0 1G
      """)
    let rows = sample.rows(excluding: [:]) { _ in task }
    #expect(rows.map(\.id) == [431, 452, 454])
    #expect(rows.map(\.bytes) == [844 * 1_048_576, 1_342_177_280, 49_152])
    #expect(
      rows.allSatisfy {
        $0.isSystemSnapshot && $0.category == .system && $0.cpu == nil && $0.power == nil
      })
    #expect(rows.allSatisfy { PulseProcessControl.inspect($0) == nil })
    #expect(PulseProcess.topDrain(in: rows) == nil)
    #expect(Sample.parse(Data("pid uid mem".utf8), started: .now) == nil)
  }

  @Test func nativeReadingsTakePrecedenceAndExpiredOrRecycledRowsDisappear() throws {
    let sample = try decode("431 88 844M")
    let native = PulseProcesses.Reading(
      parent: 1, name: "WindowServer", start: 33, bytes: 2, user: 0, system: 0)
    #expect(sample.rows(excluding: [431: native]) { _ in task }.isEmpty)
    #expect(sample.rows(excluding: [:]) { _ in nil }.isEmpty)
    #expect(
      sample.rows(excluding: [:]) { _ in .init(uid: 88, name: "WindowServer", started: 3) }.isEmpty)
    #expect(
      sample.rows(excluding: [:]) { _ in .init(uid: 501, name: task.name, started: task.started) }
        .isEmpty)
    #expect(sample.rows(excluding: [:], now: sample.sampled + .seconds(66)) { _ in task }.isEmpty)
    let replaced = Sample.decode(
      Data("PID UID MEM\n431 88 844M".utf8), started: Date(timeIntervalSince1970: 1)
    ) { _ in task }
    #expect(replaced?.entries.isEmpty == true)
  }

  @Test func reportedCPURequiresTheSameLiveSystemTaskAndARecentSample() throws {
    let sample = try decode("431 88 844M\n432 88 5M")
    let report = try #require(
      Sample.CPU.decode(Data("431 88 34.7\n432 88 0.0\n99 88 12.0".utf8), entries: sample.entries))
    let rows = sample.rows(excluding: [:], cpu: report) { _ in task }
    #expect(rows.compactMap(\.cpu) == [34.7, 0.0])
    #expect(
      rows.allSatisfy {
        $0.power == nil && $0.isSystemSnapshot && PulseProcessControl.inspect($0) == nil
      })
    #expect(report.percentages[99] == nil)
    let stale = sample.rows(excluding: [:], cpu: report, now: report.sampled + .seconds(6)) { _ in
      task
    }
    #expect(stale.allSatisfy { $0.cpu == nil })
    let reused = Sample.Entry(
      pid: 431, identity: .init(uid: 88, name: task.name, started: 8), bytes: 12)
    #expect(report.percentage(for: reused, at: report.sampled) == nil)
    for line in ["431 89 6.2", "431 88 -1", "431 88 NaN", "431 88 999999.0", "431 88 0.2 extra"] {
      #expect(Sample.CPU.decode(Data(line.utf8), entries: sample.entries) == nil)
    }
  }

  @Test func onlyTheCurrentUsersSystemLoginCanBridgeAProtectedSession() throws {
    func session(
      _ realUID: uid_t = 501, owner: uid_t = 501, parent: Int32 = 99,
      parentStart: UInt64 = 100, path: String? = "/usr/bin/login"
    ) -> Sample.Identity? {
      let login = Sample.Metadata(
        pid: 100, parent: parent, name: "login", uid: 0, realUID: realUID,
        savedUID: 0, started: 200)
      let host = Sample.Metadata(
        pid: 99, parent: 1, name: "Terminal", uid: owner, realUID: owner,
        savedUID: owner, started: parentStart)
      return Sample.Identity.session(login, parent: host, path: path, user: 501)
    }
    let login = try #require(session())
    #expect(login.sessionParent == 99)
    #expect(login.parentStarted == 100)
    #expect(session(502) == nil)
    #expect(session(owner: 502) == nil)
    #expect(session(parent: 75) == nil)
    #expect(session(parentStart: 201) == nil)
    #expect(session(path: "/tmp/login") == nil)
    #expect(session(path: nil) == nil)
  }

  @Test func onlyValidatedSessionsExtendTheFirst32MemoryRows() throws {
    let first = (200..<232).map { "\($0) 88 48M" }
    let rest = ["440 88 24M", "441 0 14M", "442 0 2600K", "443 502 100K", "444 0 31K"]
    let report = (["PID UID MEM"] + first + rest).joined(separator: "\n")
    let session = Sample.Identity(
      uid: 0, name: "login", started: 40, sessionParent: 20, parentStarted: 30)
    func identify(_ pid: Int32) -> Sample.Identity? {
      if pid == 441 { return .init(uid: 0, name: "launchd", started: 2) }
      if pid == 442 { return session }
      if pid == 444 { return .init(uid: 0, name: "login", started: 40) }
      return task
    }
    let sample = try #require(Sample.decode(Data(report.utf8), started: .now, identify: identify))
    let rows = sample.rows(excluding: [:], identify: identify)
    #expect(rows.count == 33)
    #expect(sample.sessionParents(for: rows) == [442: 20])
    #expect(sample.sessionParents(for: rows.filter { $0.id != 442 }).isEmpty)
    var recycled = session
    recycled.parentStarted = 32
    let stale = sample.rows(excluding: [:]) { $0 == 442 ? recycled : identify($0) }
    #expect(sample.sessionParents(for: stale).isEmpty)
    var moved = session
    moved.sessionParent = 35
    let changed = sample.rows(excluding: [:]) { $0 == 442 ? moved : identify($0) }
    #expect(sample.sessionParents(for: changed).isEmpty)
    let exited = sample.rows(excluding: [:]) { $0 == 442 ? nil : identify($0) }
    #expect(sample.sessionParents(for: exited).isEmpty)
  }

  @Test func reportsDoNotOverlapAndRetryOnlyAfterTheDeadline() {
    var cache = PulseSystemReport<Int>.Cache(interval: .seconds(60))
    let now = ContinuousClock.now
    let first = cache.begin(at: now)
    let duplicate = cache.begin(at: now + .seconds(3))
    #expect(first && !duplicate)
    cache.finish(844, at: now + .seconds(3), retryAfter: .seconds(30))
    let early = cache.begin(at: now + .seconds(62))
    let ready = cache.begin(at: now + .seconds(63))
    #expect(!early && ready && cache.value == 844)
    cache.finish(nil, at: now + .seconds(65), retryAfter: .seconds(30))
    let before = cache.begin(at: now + .seconds(94))
    let retry = cache.begin(at: now + .seconds(95))
    #expect(!before && retry && cache.value == nil)
  }
}
