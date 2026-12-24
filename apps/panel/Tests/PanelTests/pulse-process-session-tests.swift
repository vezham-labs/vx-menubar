import Darwin
import Foundation
import Testing

@testable import Panel

struct PulseProcessSessionTests {
  private typealias Reading = PulseProcesses.Reading
  private let current = "/tmp/Current/Session Server.app/Contents/MacOS/worker"
  private let versioned = "/tmp/2429/Session Server.app/Contents/MacOS/worker"
  private let mib: UInt64 = 1_048_576

  private func task(
    _ name: String, executable: String, parent: Int32, started: UInt64,
    megabytes: UInt64, user: uid_t = getuid()
  ) -> Reading {
    Reading(
      parent: parent, name: name, start: started, bytes: megabytes * mib,
      user: 0, system: 0, ownerID: user, executable: executable, startedMicros: started)
  }

  private func login(_ pid: Int32, started: UInt64 = 200, name: String = "login") -> PulseProcess {
    PulseProcess(
      id: pid, name: name, bytes: 5 * mib / 2, cpu: 0, start: started,
      category: .system, isSystemSnapshot: true)
  }

  @Test func servicePIDExcludesHelpersAndDoesNotChangeGroupIdentity() throws {
    var sampler = PulseProcesses()
    var readings: [Int32: Reading] = [
      50: task("worker", executable: versioned, parent: 1, started: 100, megabytes: 8),
      32: task("worker", executable: versioned, parent: 1, started: 110, megabytes: 4),
      12: task("sh", executable: "/bin/sh", parent: 32, started: 120, megabytes: 1),
      40: task("worker", executable: current, parent: 1, started: 105, megabytes: 9),
    ]
    let rows = sampler.sample(readings, apps: [:], now: 400)
    let group = try #require(rows.first { $0.id == 50 })
    #expect(group.displayedPID == 32)
    #expect(group.individualRows.map(\.displayedPID) == [12, 32, 50])
    #expect(PulseProcessControl.inspect(group) == nil)
    var order = PulseProcessOrder(field: .pid)
    #expect(order.rows(rows).map(\.displayedPID) == [32, 40])
    order.togglePin(group)
    readings[12] = nil
    readings[32] = nil
    let next = sampler.sample(readings, apps: [:], now: 500)
    #expect(order.rows(next).first?.identity == group.identity)
    #expect(order.rows(next).first?.displayedPID == 50)
  }

  @Test func sessionServersKeepTheirOwnDescendantsAndCountEachPIDOnce() throws {
    var sampler = PulseProcesses()
    let desktop = "/Applications/Desktop.app"
    var readings: [Int32: Reading] = [
      10: task(
        "Desktop", executable: desktop + "/Contents/MacOS/Desktop", parent: 1, started: 40,
        megabytes: 108),
      20: task("worker", executable: current, parent: 1, started: 100, megabytes: 51),
      30: task("worker", executable: versioned, parent: 10, started: 105, megabytes: 19),
      31: task("worker", executable: versioned, parent: 10, started: 106, megabytes: 22),
      32: task("ssh", executable: "/usr/bin/ssh", parent: 30, started: 107, megabytes: 3),
      33: task("bash", executable: "/bin/bash", parent: 31, started: 108, megabytes: 1),
    ]
    var sessions = [PulseProcess]()
    var parents = [Int32: Int32]()
    for index in 0..<74 {
      let pid = Int32(1_000 + index)
      sessions.append(login(pid))
      parents[pid] = 20
      readings[pid + 100] = task(
        "bash", executable: "/bin/bash", parent: pid, started: 300, megabytes: 4)
    }
    let rows = sampler.sample(
      readings, apps: [10: "Desktop"], now: 500, appPaths: [10: desktop],
      protectedRows: sessions, sessionParents: parents)
    let ordered = PulseProcessOrder().rows(rows)
    #expect(ordered.map(\.id) == [20, 10, 30])
    #expect(ordered.map(\.name) == ["Session Server", "Desktop", "Session Server"])
    #expect(ordered.map(\.bytes) == [532 * mib, 108 * mib, 45 * mib])
    let primary = try #require(rows.first { $0.id == 20 })
    let secondary = try #require(rows.first { $0.id == 30 })
    #expect(primary.serviceURL?.path == "/tmp/Current/Session Server.app")
    #expect(secondary.serviceURL?.path == "/tmp/2429/Session Server.app")
    #expect(primary.individualRows.allSatisfy { $0.serviceURL == nil })
    #expect(primary.individualRows.count == 149)
    #expect(primary.memberBreakdown.map(\.name) == ["bash", "login", "worker"])
    #expect(primary.memberBreakdown.map(\.count) == [74, 74, 1])
    #expect(primary.memberBreakdown.reduce(UInt64(0)) { $0 + $1.bytes } == primary.bytes)
    #expect(primary.power == nil)
    #expect(secondary.individualRows.map(\.id).sorted() == [30, 31, 32, 33])
    let protected = primary.individualRows.filter(\.isSystemSnapshot)
    #expect(protected.count == 74)
    #expect(
      protected.allSatisfy { $0.category == .system && PulseProcessControl.inspect($0) == nil })
    let expected = Array(readings.keys) + sessions.map(\.id)
    #expect(rows.flatMap(\.individualRows).map(\.id).sorted() == expected.sorted())
  }

  @Test func verifiedLoginJoinsOnFirstTickThenReplacesPendingMemoryOnce() throws {
    let host = task("worker", executable: current, parent: 1, started: 100, megabytes: 51)
    let shell = task("bash", executable: "/bin/bash", parent: 30, started: 300, megabytes: 4)
    let inputs: [Int32: Reading] = [20: host, 40: shell]
    let identity = PulseProcessSystem.Identity(
      uid: 0, name: "login", started: 200, sessionParent: 20, parentStarted: 100)
    func identify(_ pid: Int32) -> PulseProcessSystem.Identity? { pid == 30 ? identity : nil }
    var sampler = PulseProcesses()
    let pending = PulseProcesses.protectedTasks(in: inputs, report: nil, identify: identify)
    let first = try #require(
      sampler.sample(
        inputs, apps: [:], now: 100,
        protectedRows: pending.rows, sessionParents: pending.parents
      ).first)
    #expect(first.members.map(\.id) == [20, 30, 40])
    #expect(first.memoryPending)
    #expect(first.bytes == 55 * mib)
    #expect(PulseFormat.memory(first.bytes, pending: first.memoryPending) == "≥55 MB")
    #expect(PulseFormat.memory(0, pending: true) == "—")
    #expect(first.memberBreakdown.first(where: { $0.name == "login" })?.memoryPending == true)
    let frame = try #require(
      PulseProcessSystem.decode(
        Data("PID UID MEM %CPU POWER\n30 0 2M+ 0.1 0.2\n".utf8), started: .now, includeRates: true,
        identify: identify))
    let measured = PulseProcesses.protectedTasks(in: inputs, report: frame, identify: identify)
    let next = try #require(
      sampler.sample(
        inputs, apps: [:], now: 200,
        protectedRows: measured.rows, sessionParents: measured.parents
      ).first)
    #expect(next.identity == first.identity)
    #expect(next.members.map(\.id) == [20, 30, 40])
    #expect(!next.memoryPending)
    #expect(next.bytes == 57 * mib)
    #expect(next.cpu == 0.1)
    let missing = PulseProcesses.protectedTasks(in: inputs, report: frame) { _ in nil }
    #expect(missing.rows.isEmpty && missing.parents.isEmpty)
    let recycled = PulseProcesses.protectedTasks(in: inputs, report: nil) { _ in
      var differentHost = identity
      differentHost.parentStarted = 99
      return differentHost
    }
    #expect(recycled.rows.isEmpty && recycled.parents.isEmpty)
  }

  @Test func nestedHelpersStayWithTheRegisteredDesktopApp() throws {
    let desktop = "/Applications/Desktop.app"
    let nested = desktop + "/Contents/Frameworks/Helper.app/Contents/MacOS/worker"
    var sampler = PulseProcesses()
    let rows = sampler.sample(
      [
        10: task(
          "Desktop", executable: desktop + "/Contents/MacOS/Desktop", parent: 1,
          started: 40, megabytes: 30),
        20: task("worker", executable: nested, parent: 1, started: 100, megabytes: 5),
        30: task("bash", executable: "/bin/bash", parent: 20, started: 105, megabytes: 1),
      ], apps: [10: "Desktop"], now: 500, appPaths: [10: desktop])
    #expect(rows.count == 1)
    let row = try #require(rows.first)
    #expect(row.serviceURL == nil)
    #expect(row.members.count == 3)
    #expect(row.name == "Desktop")
  }

  @Test func staleOrMismatchedLoginMappingsCannotAdoptAShell() {
    let foreign: uid_t = getuid() == 501 ? 502 : 501
    func joined(
      _ intermediate: PulseProcess, parent: Int32 = 20, owner: uid_t = getuid(),
      shellOwner: uid_t = getuid()
    ) -> Bool {
      var sampler = PulseProcesses()
      let rows = sampler.sample(
        [
          20: task(
            "worker", executable: current, parent: 1, started: 100, megabytes: 51, user: owner),
          40: task(
            "bash", executable: "/bin/bash", parent: 30, started: 300, megabytes: 4,
            user: shellOwner),
        ], apps: [:], now: 500, protectedRows: [intermediate], sessionParents: [30: parent])
      return rows.contains { $0.id == 20 && $0.individualRows.contains { $0.id == 40 } }
    }
    #expect(joined(login(30)))
    #expect(!joined(login(30, started: 99)))
    #expect(!joined(login(30, started: 301)))
    #expect(!joined(login(31)))
    #expect(!joined(login(30), parent: 999))
    #expect(!joined(login(30, name: "other")))
    #expect(!joined(login(30), owner: foreign))
    #expect(!joined(login(30), shellOwner: foreign))
    var unverified = login(30)
    unverified.isSystemSnapshot = false
    #expect(!joined(unverified))
  }
}
