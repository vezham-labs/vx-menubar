import Darwin
import Foundation
import Testing

@testable import Panel

struct PulseProcessInspectionTests {
  private func tool(_ path: String, uid: uid_t = 777, parent: Int32 = 1, start: UInt64 = 5)
    -> PulseProcesses.Reading
  {
    .init(
      parent: parent, name: "Worker", start: start, bytes: 50, user: 1, system: 1, ownerID: uid,
      executable: path)
  }

  @Test func standaloneGroupingRequiresTheSameExecutableAndUser() {
    var sampler = PulseProcesses()
    let worker = "/Applications/Worker"
    let groups = sampler.sample(
      [
        12: tool(worker), 11: tool(worker, start: 20),
        13: tool(worker, uid: 888), 14: tool("/tmp/Worker"),
      ], apps: [:], now: 100)
    #expect(groups.count == 3)
    let group = groups.first { $0.isExecutableGroup }
    #expect(group?.id == 12)
    #expect(group?.bytes == 100)
    #expect(group?.members.map(\.id) == [11, 12])
    #expect(groups.flatMap(\.individualRows).map(\.id).sorted() == [11, 12, 13, 14])
    #expect(groups.flatMap(\.individualRows).allSatisfy { $0.members.isEmpty })
  }

  @Test func independentlyLaunchedHelpersNeedAnUnambiguousOwner() {
    let path = "/Applications/One.app"
    let executable = path + "/Contents/MacOS/One"
    let worker = path + "/Contents/XPCServices/Task.xpc/Contents/MacOS/Task"
    var sampler = PulseProcesses()
    let groups = sampler.sample(
      [
        10: tool(executable), 11: tool(worker), 12: tool(worker, uid: 778, parent: 10),
        13: tool(path + "/Contents-Other/Task"),
      ], apps: [10: "One"], now: 100, appPaths: [10: path])
    #expect(groups.count == 3)
    #expect(groups.first { $0.id == 10 }?.members.map(\.id) == [10, 11])
    let ambiguous = sampler.sample(
      [
        10: tool(executable), 11: tool(worker), 12: tool(executable),
      ], apps: [10: "One", 12: "One"], now: 200, appPaths: [10: path, 12: path])
    #expect(ambiguous.count == 3)
  }

  @Test func registeredWebKitServicesStayWithOneVerifiedClient() {
    let bundle = "com.apple.WebKit.WebContent"
    let system =
      "/System/Library/Frameworks/WebKit.framework/XPCServices/\(bundle).xpc/Contents/MacOS/\(bundle)"
    let app = "/Applications/Example.app"
    let main = tool(app + "/Contents/MacOS/Example")
    let helpers: [Int32: PulseProcesses.Reading] = [
      10: main, 11: tool(system), 12: tool(system, uid: 888), 13: tool("/tmp/" + bundle),
      14: tool(system, start: 4),
    ]
    let apps: [Int32: String] = [
      10: "Example", 11: "Example Web Content", 12: "Example Web Content",
      13: "Example Web Content", 14: "Example Web Content", 15: "Example",
    ]
    let bundles: [Int32: String] = [11: bundle, 12: bundle, 13: bundle, 14: bundle]
    let ids: Set<Int32> = [11, 12, 13, 14]
    var sampler = PulseProcesses()
    let rows = sampler.sample(
      helpers,
      apps: apps, now: 100, bundles: bundles, accessories: ids, appPaths: [10: app])
    #expect(rows.count == 4)
    #expect(rows.first { $0.id == 10 }?.members.map(\.id) == [10, 11])
    let ambiguous = sampler.sample(
      [10: main, 11: tool(system), 15: main], apps: apps, now: 200,
      bundles: bundles, accessories: ids, appPaths: [10: app, 15: app])
    #expect(ambiguous.count == 3)
  }

  @Test func topDrainIgnoresIdleSamplesAndPreservesIndividualPowerShares() {
    var sampler = PulseProcesses()
    let tool = tool("/usr/bin/worker")
    let other = self.tool("/usr/bin/other")
    let idle = sampler.sample([10: tool, 11: tool, 12: other], apps: [:], now: 100)
    #expect(PulseProcess.topDrain(in: idle) == nil)
    var first = tool
    var second = tool
    var third = other
    first.energy = 25
    second.energy = 35
    third.energy = 40
    let groups = sampler.sample([10: first, 11: second, 12: third], apps: [:], now: 200)
    #expect(PulseProcess.topDrain(in: groups)?.power == 60)
    #expect(PulseProcess.topDrain(in: groups.flatMap(\.individualRows))?.id == 12)
  }

  @Test func inspectionIsScopedToTheSelectedProcessAndChecksItsLifetime() throws {
    let pid = getpid()
    let usage = try #require(PulseProcesses.usage(pid))
    var row = PulseProcess(
      id: pid, name: "Test", bytes: 0, cpu: nil, start: usage.ri_proc_start_abstime)
    let snapshot = try #require(PulseProcessInspection.read(row, includePaths: false))
    #expect(snapshot.identity == row.identity)
    #expect(snapshot.started != nil)
    #expect((snapshot.threads ?? 0) > 0)
    #expect(snapshot.executable != nil)
    #expect(snapshot.files?.paths.isEmpty != false)
    let grouped = PulseProcess(
      id: pid, name: "Test", bytes: 0, cpu: nil, start: row.start, members: [row, row])
    #expect(PulseProcessInspection.read(grouped, includePaths: false) == nil)
    #expect(PulseProcessControl.inspect(grouped) == nil)
    row.start += 1
    #expect(PulseProcessInspection.read(row, includePaths: true) == nil)
  }
}
