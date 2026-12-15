import CoreGraphics
import Testing

@testable import Panel

@MainActor
struct MirroringTests {
  private func display(
    _ id: UInt32, mirrors source: UInt32? = nil, physical: Bool = true, adjustable: Bool = true
  ) -> Mirroring.Endpoint {
    Mirroring.Endpoint(
      id: id, source: source ?? id, physical: physical, adjustable: adjustable,
      mirrored: source != nil)
  }

  @Test func hiddenHardwarePeersUseOnlyTheirOwnGroupsWindow() {
    let endpoints = [
      display(40, mirrors: 1), display(1, mirrors: 1), display(2, mirrors: 2),
      display(8, mirrors: 2), display(3, mirrors: 2, physical: false), display(4),
    ]
    let result = Mirroring.routes(endpoints, visible: [2, 1])
    #expect(
      result == [
        Mirroring.Route(id: 2, host: 2), .init(id: 1, host: 1),
        .init(id: 8, host: 2), .init(id: 40, host: 1),
      ])
    #expect(Mirroring.routes(endpoints, visible: [2, 8]).map(\.id) == [2, 8])
    #expect(Mirroring.routes(endpoints, visible: [40]).map(\.id) == [40, 1])
  }

  @Test func visibleDisplaysRemainWhenDiscoveryIsUnavailable() {
    #expect(Mirroring.routes([], visible: [8, 5]).map(\.id) == [8, 5])
  }

  @Test func startsOnMainAndSkipsUnavailableDisplays() throws {
    let inputs = [
      display(5), display(9, physical: false), display(4), display(1, adjustable: false),
      display(2),
    ]
    let plan = try Mirroring.plan(inputs, main: 4)
    #expect(plan == Mirroring.Plan(source: 4, targets: [2, 5]))
    #expect(throws: Mirroring.Failure.unavailable) {
      try Mirroring.plan(inputs, main: 9)
    }
    #expect(throws: Mirroring.Failure.unavailable) {
      try Mirroring.plan([display(4)], main: 4)
    }
  }

  @Test func stopsOnlyExistingMirrorPeers() throws {
    let inputs = [
      display(4), display(2, mirrors: 1), display(5, mirrors: 5), display(1, mirrors: 1),
      display(6, mirrors: 5),
    ]
    let plan = try Mirroring.plan(inputs, main: 4)
    #expect(plan == Mirroring.Plan(source: kCGNullDirectDisplay, targets: [2, 6]))
  }

  @Test func refusesIncompleteOrProtectedGroups() {
    let source = display(4, mirrors: 4)
    let peer = display(7, mirrors: 4)
    for incomplete in [[source], [peer], [source, display(9, mirrors: 5)]] {
      #expect(throws: Mirroring.Failure.changed) {
        try Mirroring.plan(incomplete, main: 4)
      }
    }
    for protected in [
      display(8, mirrors: 4, physical: false), display(8, mirrors: 4, adjustable: false),
    ] {
      #expect(throws: Mirroring.Failure.unavailable) {
        try Mirroring.plan([source, peer, protected], main: 4)
      }
    }
  }

  @Test func restoresSavedArrangementOnlyForTheSameGroup() {
    let group = [display(1, mirrors: 1), display(2, mirrors: 1)]
    #expect(Mirroring.canRestore([2, 1], in: group))
    #expect(!Mirroring.canRestore([1, 3], in: group))
    #expect(!Mirroring.canRestore([1, 2], in: group + [display(3, mirrors: 1)]))
    let other = [display(3, mirrors: 3), display(4, mirrors: 3)]
    #expect(!Mirroring.canRestore([1, 2, 3, 4], in: group + other))
  }
}

@Test func mirrorGroupUsesOneShadeAtTheDarkestRequestedOpacity() {
  var levels = ShadeLevels()
  #expect(levels.update(owner: 10, group: 10, opacity: 0.4) == nil)
  #expect(levels.update(owner: 11, group: 10, opacity: 0.7) == nil)
  #expect(levels.opacity(for: 10) == 0.7)
  #expect(levels.update(owner: 11, group: 10, opacity: 0.1) == 10)
  #expect(levels.opacity(for: 10) == 0.4)
  #expect(levels.remove(owner: 10) == 10)
  #expect(levels.opacity(for: 10) == 0.1)
  #expect(levels.remove(owner: 11) == 10)
  #expect(levels.opacity(for: 10) == 0)
}

@Test func movingShadeBetweenGroupsClearsItsOldWindow() {
  var levels = ShadeLevels()
  _ = levels.update(owner: 11, group: 10, opacity: 1.5)
  #expect(levels.opacity(for: 10) == 1)
  #expect(levels.update(owner: 11, group: 11, opacity: 0.6) == 10)
  #expect(levels.opacity(for: 10) == 0 && levels.opacity(for: 11) == 0.6)
  #expect(levels.update(owner: 11, group: 11, opacity: 0) == 11)
  #expect(levels.opacity(for: 11) == 0)
  #expect(levels.update(owner: 11, group: 11, opacity: .nan) == nil)
  #expect(levels.opacity(for: 11) == 0)
}
