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

  @Test func identicalSystemHelpersSplitByVerifiedAppBeforeToolGrouping() {
    let autofill =
      "/System/Volumes/Preboot/Cryptexes/OS/System/Library/PrivateFrameworks/SafariPlatformSupport.framework/Versions/A/XPCServices/com.apple.SafariPlatformSupport.Helper.xpc/Contents/MacOS/com.apple.SafariPlatformSupport.Helper"
    let second = "/Applications/Second.app"
    let rows: [Int32: Row] = [
      10: row(app + "/Contents/MacOS/Example", 1),
      11: row(second + "/Contents/MacOS/Second", 2),
      12: row(autofill, 3), 13: row(autofill, 4), 14: row(autofill, 5),
      15: row("/tmp" + autofill, 6),
    ]
    let owners = Group.clients(readings: rows, appPaths: [10: app, 11: second], user: 501) {
      pid, _ in
      switch pid {
      case 11, 13: return Group(resource: 51, jetsam: 78)
      case 14: return nil
      default: return pair
      }
    }
    #expect(owners == [12: 10, 13: 11])
  }

  @Test func dockExtrasRequireTheRealDockAndMatchingKernelIDs() {
    let dock = "/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock"
    let extra =
      "/System/Library/CoreServices/Dock.app/Contents/XPCServices/com.apple.dock.extra.xpc/Contents/MacOS/com.apple.dock.extra"
    let rows: [Int32: Row] = [
      10: row(app + "/Contents/MacOS/Example", 1), 11: row(dock, 2),
      12: row(extra, 3), 13: row(extra, 4), 14: row(extra, 1), 15: row("/tmp" + extra, 5),
    ]
    let owners = Group.clients(readings: rows, appPaths: [10: app], user: 501) { pid, _ in
      pid == 13 ? Group(resource: 51, jetsam: 78) : pair
    }
    #expect(owners == [12: 11])
  }

  @Test func dockOwnsInternalAndExternalTilesWithoutSplittingTheSameExecutable() {
    let package = "/System/Library/CoreServices/Dock.app/Contents"
    func tile(_ name: String) -> String {
      "\(package)/XPCServices/\(name).xpc/Contents/MacOS/\(name)"
    }
    let arm = tile("com.apple.dock.external.extra.arm64")
    let intel = tile("com.apple.dock.external.extra.x86-64")
    let rows: [Int32: Row] = [
      10: row(package + "/MacOS/Dock", 1),
      11: row(tile("com.apple.dock.extra"), 2),
      12: row(arm, 3), 13: row(arm, 4), 14: row(arm, 5), 15: row(arm, 6),
      16: row(intel, 7),
    ]
    let owners = Group.clients(readings: rows, appPaths: [:], user: 501) { _, _ in pair }
    #expect(owners == [11: 10, 12: 10, 13: 10, 14: 10, 15: 10, 16: 10])
  }

  @Test func dockHelperRequiresTheExactServiceAndMatchingDockLifetime() {
    let package = "/System/Library/CoreServices/Dock.app/Contents"
    let helper = package + "/XPCServices/DockHelper.xpc/Contents/MacOS/DockHelper"
    let rows: [Int32: Row] = [
      10: row(package + "/MacOS/Dock", 2), 11: row(helper, 3), 12: row(helper, 4),
      13: row(helper, 1), 14: row("/tmp" + helper, 5), 15: row(helper, 6, user: 502),
      16: row(helper, 7, parent: 99), 17: row(helper, 8),
    ]
    let owners = Group.clients(readings: rows, appPaths: [:], user: 501) { pid, _ in
      if pid == 12 { return Group(resource: 51, jetsam: 78) }
      if pid == 17 { return nil }
      return pair
    }
    #expect(owners == [11: 10])
  }

  @Test func externalTilesRequireAnUnambiguousLiveDockFromTheSameUser() {
    let package = "/System/Library/CoreServices/Dock.app/Contents"
    let host = row(package + "/MacOS/Dock", 2)
    let name = "com.apple.dock.external.extra.arm64"
    let tile = "\(package)/XPCServices/\(name).xpc/Contents/MacOS/\(name)"
    var rows: [Int32: Row] = [
      10: row(app + "/Contents/MacOS/Example", 1), 11: host,
      12: row(tile, 3), 13: row(tile, 1), 14: row(tile, 4, user: 502),
      15: row(tile, 5, parent: 10), 16: row("/tmp" + tile, 6), 17: row(tile + ".other", 7),
      18: row(tile, 8), 19: row(tile, 9),
    ]
    func owners() -> [Int32: Int32] {
      Group.clients(readings: rows, appPaths: [10: app], user: 501) { pid, _ in
        if pid == 18 { return Group(resource: 51, jetsam: 78) }
        if pid == 19 { return nil }
        return pair
      }
    }
    #expect(owners() == [12: 11])
    rows[20] = host
    #expect(owners().isEmpty)
    rows[11] = nil
    rows[20] = nil
    #expect(owners().isEmpty)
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
