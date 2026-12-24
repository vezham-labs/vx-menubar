import Foundation
import Testing

@testable import Panel

struct PulseProcessSystemTests {
  private typealias Sample = PulseProcessSystem
  private let task = Sample.Identity(uid: 88, name: "WindowServer", started: 1_234_567)

  private func decode(_ body: String, includeRates: Bool = true) throws -> Sample {
    try #require(
      Sample.decode(
        Data(("Processes: 685 total\nPID UID    MEM  %CPU POWER\n" + body).utf8),
        started: Date(timeIntervalSince1970: 20), includeRates: includeRates
      ) { _ in task })
  }

  @Test func firstReportProvidesMemoryAndSuppressesUnreliableCPU() throws {
    let sample = try decode(
      """
      431 88 844M 34.7 0.1
      431 88 900M 0.0 0.1
      452 88 1.25G 8.3 0.1
      454 88 48K 0.0 0.1
      455 88 N/A 8.5 0.1
      457 88 NaNM 8.5 0.1
      458 88 -2G 8.5 0.1
      459 88 24M 8.5 extra 0.1
      460 88 0B 0.0 0.1
      0 88 53M 2.2 0.1
      1 88 2M 1.0 0.1
      461 501 7G 40.0 0.1
      462 0 1G 6.0 0.1
      """, includeRates: false)
    let rows = sample.rows(excluding: [:]) { _ in task }
    #expect(rows.map(\.id) == [431, 452, 454])
    #expect(rows.map(\.bytes) == [844 * 1_048_576, 1_342_177_280, 49_152])
    #expect(
      rows.allSatisfy {
        $0.isSystemSnapshot && $0.category == .system && $0.cpu == nil && $0.power == nil
          && $0.powerScore == nil
      })
    #expect(rows.allSatisfy { PulseProcessControl.inspect($0) == nil })
    #expect(PulseProcess.topDrain(in: rows) == nil)
  }

  @Test func headerRequiresNumericColumnsInTheReportedOrder() {
    for header in [
      "PID UID MEM", "PID UID MEM %CPU", "PID MEM UID %CPU POWER", "PID UID MEM CPU POWER",
      "PID UID MEM %CPU COMMAND",
    ] {
      #expect(Sample.parse(Data(header.utf8), started: .now, includeRates: true) == nil)
    }
  }

  @Test func numericColumnsAcceptPaddingAndMarkersWithoutAcceptingMalformedFields() throws {
    let report =
      "ignored\n\tPID  UID\tMEM\t%CPU  POWER  \r\n"
      + "  123\t88  0.125M+\t12.75 12.8 \r\n"
      + "124 88 4B- 0.03125 0.0\n"
      + "125 88 1K 3.2.1 0.0\n"
      + "126 88 1K . 0.0\n"
      + "127 88 1..2M 0.0 0.0\n"
      + "128 88 2e1M 0.0 0.0\n"
      + "129 88 4M 1.0 extra 0.0\n"
      + "999999999999999999999999 88 1K 1.0 0.0\n"
      + "130 999999999999999999999999 1K 1.0 0.0\n"
      + "131 88 1000000T 0.0 0.0\n"
      + "132 88 1K 1.0000000000000001 0.0"
    var lookedUp: [Int32] = []
    let sample = try #require(
      Sample.decode(Data(report.utf8), started: .now, includeRates: true) { pid in
        lookedUp.append(pid)
        return task
      })
    #expect(lookedUp == [123, 124, 125, 126, 132])
    #expect(sample.entries.map(\.bytes) == [131072, 4, 1024, 1024, 1024])
    #expect(sample.entries.map(\.cpu) == [12.75, 0.03125, nil, nil, 1])
  }

  @Test func systemRowsAreIndependentOfUserMemoryRanks() throws {
    let users = (1...200).map { "\($0 + 100) 501 1M 0 0" }.joined(separator: "\n")
    let report = "PID UID MEM %CPU POWER\n\(users)\n  \t\n450 88 1M 0 0\n451 88 1M 0 0"
    var lookedUp: [Int32] = []
    let sample = try #require(
      Sample.decode(Data(report.utf8), started: .now, includeRates: false) { pid in
        lookedUp.append(pid)
        return task
      })
    #expect(lookedUp == [450, 451])
    #expect(sample.entries.map(\.pid) == [450, 451])
  }

  @Test func serviceAccountsRequireConsistentCredentials() {
    func identity(_ uid: uid_t, _ real: uid_t, _ saved: uid_t) -> Sample.Identity? {
      let read = Sample.Identity.reader(
        user: 501,
        metadata: { pid in
          .init(
            pid: pid, parent: 1, name: "service", uid: uid, realUID: real, savedUID: saved,
            started: 1)
        })
      return read(555)
    }
    #expect(identity(202, 202, 202)?.uid == 202)
    #expect(identity(88, 0, 0)?.uid == 88)
    #expect(identity(202, 202, 501) == nil)
    #expect(identity(202, 501, 202) == nil)
    #expect(identity(502, 502, 502) == nil)
    #expect(identity(0, 501, 0) == nil)
  }

  @Test func pidOneIsOnlyVisibleAsAReadOnlySystemLaunchd() throws {
    let header = "PID UID MEM %CPU POWER\n"
    func report(uid: uid_t, name: String) throws -> [PulseProcess] {
      let identity = Sample.Identity(uid: uid, name: name, started: 1)
      let result = try #require(
        Sample.decode(
          Data((header + "1 \(uid) 24M 0.1 0").utf8),
          started: .now, includeRates: true
        ) { _ in identity })
      var probe = PulseProcesses()
      return probe.sample(
        [:], apps: [:], now: 1, protectedRows: result.rows(excluding: [:]) { _ in identity })
    }
    let rows = try report(uid: 0, name: "launchd")
    let row = try #require(rows.first)
    #expect(row.id == 1 && row.isSystemSnapshot)
    #expect(PulseProcessControl.inspect(row) == nil)
    #expect(try report(uid: 88, name: "launchd").isEmpty)
    #expect(try report(uid: 0, name: "other").isEmpty)
  }

  @Test func parentLookupsAreSharedOnlyWithinOneValidationPass() {
    var parentStart: UInt64 = 100
    var parentReads = 0
    var childReads = 0
    var pathReads = 0
    func metadata(_ pid: Int32) -> Sample.Metadata? {
      if pid == 10 {
        parentReads += 1
        return Sample.Metadata(
          pid: pid, parent: 1, name: "Terminal", uid: 501, realUID: 501, savedUID: 501,
          started: parentStart)
      }
      childReads += 1
      return Sample.Metadata(
        pid: pid, parent: 10, name: "login", uid: 0, realUID: 501, savedUID: 0, started: 200)
    }
    func path(_ pid: Int32) -> String? {
      pathReads += 1
      return pid == 13 ? "/tmp/login" : "/usr/bin/login"
    }
    let collect = Sample.Identity.reader(user: 501, metadata: metadata, path: path)
    #expect(collect(11)?.parentStarted == 100)
    #expect(collect(12)?.parentStarted == 100)
    #expect(collect(13) == nil)
    #expect(parentReads == 1)
    #expect(childReads == 3)
    #expect(pathReads == 3)

    parentStart = 300
    let validate = Sample.Identity.reader(user: 501, metadata: metadata, path: path)
    #expect(validate(11) == nil)
    #expect(parentReads == 2)
    #expect(childReads == 4)
  }

  @Test func changeMarkersPreserveTheCurrentFootprintAndMeasuredCPU() throws {
    let sample = try decode(
      """
      431 88 844M- 34.7 34.9
      432 88 1.25G+ 0.0 0.1
      433 88 2577K 86.2 86.7
      434 88 2577K++ 1.7 0.1
      435 88 8M+- 1.8 0.1
      """)
    let rows = sample.rows(excluding: [:]) { _ in task }
    #expect(rows.map(\.id) == [431, 432, 433])
    #expect(rows.map(\.bytes) == [844 * 1_048_576, 1_342_177_280, 2577 * 1024])
    #expect(rows.compactMap(\.cpu) == [34.7, 0.0, 86.2])
    #expect(rows.compactMap(\.powerScore) == [34.9, 0.1, 86.7])
    #expect(rows.allSatisfy { $0.power == nil && PulseProcessControl.inspect($0) == nil })
  }

  @Test func invalidCPUIsUnavailableAndDoesNotRemoveMemory() throws {
    for invalid in ["N/A", "-1.0", "NaN", "infinity", "999999.0", "1,5", "3.4+"] {
      let sample = try decode("431 88 844M \(invalid) 0.2")
      let row = try #require(sample.rows(excluding: [:]) { _ in task }.first)
      #expect(row.cpu == nil)
      #expect(row.bytes == 844 * 1_048_576)
    }
  }

  @Test func nativeReadingsTakePrecedenceAndExpiredOrRecycledRowsDisappear() throws {
    let sample = try decode("431 88 844M 34.7 35.1")
    let native = PulseProcesses.Reading(
      parent: 1, name: "WindowServer", start: 33, bytes: 2, user: 0, system: 0)
    #expect(sample.rows(excluding: [431: native]) { _ in task }.isEmpty)
    #expect(sample.rows(excluding: [:]) { _ in nil }.isEmpty)
    #expect(
      sample.rows(excluding: [:]) { _ in .init(uid: 88, name: "WindowServer", started: 3) }.isEmpty)
    #expect(
      sample.rows(excluding: [:]) { _ in .init(uid: 501, name: task.name, started: task.started) }
        .isEmpty)
    #expect(
      sample.rows(excluding: [:], now: sample.sampled + .milliseconds(3999)) { _ in task }.count
        == 1)
    #expect(sample.rows(excluding: [:], now: sample.sampled + .seconds(4)) { _ in task }.isEmpty)
    let replaced = Sample.decode(
      Data("PID UID MEM %CPU POWER\n431 88 844M 34.7 35.1".utf8),
      started: Date(timeIntervalSince1970: 1),
      includeRates: true
    ) { _ in task }
    #expect(replaced?.entries.isEmpty == true)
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

  @Test func smallSystemTasksStayReadOnlyAndOnlyVerifiedLoginsBridgeSessions() throws {
    let first = (200..<232).map { "\($0) 88 48M 0.0 0.0" }
    let rest = [
      "440 88 24M 0.0 0.1", "441 0 14M 0.0 0.1", "442 0 2600K+ 1.5 0.1", "443 502 100K 0.0 0.1",
      "444 0 31K 0.0 0.1",
    ]
    let report = (["PID UID MEM %CPU POWER"] + first + rest).joined(separator: "\n")
    let session = Sample.Identity(
      uid: 0, name: "login", started: 40, sessionParent: 20, parentStarted: 30)
    func identify(_ pid: Int32) -> Sample.Identity? {
      if pid == 441 { return .init(uid: 0, name: "launchd", started: 2) }
      if pid == 442 { return session }
      if pid == 444 { return .init(uid: 0, name: "login", started: 40) }
      return task
    }
    let sample = try #require(
      Sample.decode(Data(report.utf8), started: .now, includeRates: true, identify: identify))
    let rows = sample.rows(excluding: [:], identify: identify)
    #expect(rows.count == 36)
    #expect(rows.suffix(4).map(\.id) == [440, 441, 442, 444])
    #expect(rows.allSatisfy { $0.isSystemSnapshot && PulseProcessControl.inspect($0) == nil })
    #expect(rows.first { $0.id == 442 }?.cpu == 1.5)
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

}
