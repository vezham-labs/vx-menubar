import Testing

@testable import Panel

struct PulseResourceGroupTests {
  typealias Group = PulseResourceGroup
  typealias Row = PulseProcesses.Reading
  let app = "/Applications/Example.app"
  let metal =
    "/System/Library/Frameworks/Metal.framework/Versions/A/XPCServices/MTLCompilerService.xpc/Contents/MacOS/MTLCompilerService"
  let update =
    "/System/Library/PrivateFrameworks/CascadeSets.framework/Versions/A/XPCServices/SetStoreUpdateService.xpc/Contents/MacOS/SetStoreUpdateService"
  let pair = Group(resource: 51, jetsam: 77)

  private func row(_ path: String, _ start: UInt64, user: UInt32 = 501, parent: Int32 = 1) -> Row {
    Row(
      parent: parent, name: "service", start: start, bytes: 42, user: 0, system: 0,
      ownerID: user, executable: path)
  }

  @Test func onlyExactSystemServicesWithBothIDsJoin() {
    let rows: [Int32: Row] = [
      10: row(app + "/Contents/MacOS/Example", 3), 11: row(metal, 4), 12: row(update, 8),
      13: row(metal, 4), 14: row(update, 7), 15: row(metal, 7, user: 502),
      16: row("/tmp" + update, 7), 17: row(metal, 6, parent: 9), 18: row(update, 1),
      19: row(update, 9),
    ]
    let owners = Group.clients(readings: rows, appPaths: [10: app], user: 501) { pid, _ in
      if pid == 13 { return Group(resource: 51, jetsam: 78) }
      if pid == 14 { return Group(resource: 52, jetsam: 77) }
      if pid == 19 { return nil }
      return pair
    }
    #expect(owners == [11: 10, 12: 10])
  }

  @Test func ambiguousAndMissingClientsStaySeparate() {
    let client = row(app + "/Contents/MacOS/Example", 1)
    let rows: [Int32: Row] = [10: client, 11: client, 12: row(metal, 3)]
    for paths: [Int32: String] in [[10: app, 11: app], [10: "/Applications/Other.app"], [:]] {
      let owners = Group.clients(readings: rows, appPaths: paths, user: 501) { _, _ in pair }
      #expect(owners.isEmpty)
    }
  }
}
