import Testing

@testable import Panel

struct PulseProcessesTests {
  private func reading(
    _ user: UInt64, system: UInt64 = 0, start: UInt64 = 5, parent: Int32 = 1, bytes: UInt64 = 100,
    energy: UInt64 = 0
  ) -> PulseProcesses.Reading {
    .init(
      parent: parent, name: "worker", start: start, bytes: bytes, user: user, system: system,
      energy: energy)
  }

  @Test func groupsDescendantsAndAllowsMulticoreCPU() {
    var sampler = PulseProcesses()
    let apps: [Int32: String] = [10: "Editor"]
    let first = sampler.sample(
      [10: reading(5), 11: reading(10, parent: 10), 12: reading(0, parent: 11)],
      apps: apps, now: 100)
    #expect(first.count == 1)
    #expect(first.first?.id == 10)
    #expect(first.first?.name == "Editor")
    #expect(first.first?.category == .app)
    #expect(first.first?.helpers == 2)
    #expect(first.first?.bytes == 300)
    #expect(first.first?.cpu == nil)
    #expect(first.first?.members.map(\.id) == [10, 11, 12])
    let second = sampler.sample(
      [10: reading(85, system: 10), 11: reading(65, parent: 10), 12: reading(5, parent: 11)],
      apps: apps, now: 200)
    #expect(second.count == 1)
    #expect(second.first?.identity == first.first?.identity)
    #expect(second.first?.bytes == 300)
    #expect(second.first?.cpu == 150)
    #expect(second.first?.members.compactMap(\.cpu) == [90, 55, 5])
  }

  @Test func nearestAppOwnsItsHelpersAndStandaloneProcessesStaySeparate() {
    var sampler = PulseProcesses()
    let rows = sampler.sample(
      [
        10: reading(0), 11: reading(0, parent: 10), 12: reading(0, parent: 11),
        13: reading(0, parent: 20), 14: reading(0, start: 2, parent: 10),
      ],
      apps: [10: "Terminal", 11: "Editor"], now: 100)
    #expect(
      rows.sorted { $0.id < $1.id } == [
        PulseProcess(id: 10, name: "Terminal", bytes: 100, cpu: nil, start: 5, category: .app),
        PulseProcess(
          id: 11, name: "Editor", bytes: 200, cpu: nil, start: 5, category: .app,
          members: [
            PulseProcess(id: 11, name: "Editor", bytes: 100, cpu: nil, start: 5, category: .app),
            PulseProcess(id: 12, name: "worker", bytes: 100, cpu: nil, start: 5),
          ]),
        PulseProcess(id: 13, name: "worker", bytes: 100, cpu: nil, start: 5),
        PulseProcess(id: 14, name: "worker", bytes: 100, cpu: nil, start: 2),
      ])
  }

  @Test func droppedHelpersAndRecycledPIDsDoNotSkewCPU() {
    var sampler = PulseProcesses()
    let apps: [Int32: String] = [10: "Editor"]
    _ = sampler.sample([10: reading(4), 11: reading(150, parent: 10)], apps: apps, now: 100)
    let rows = sampler.sample(
      [10: reading(24), 11: reading(200, start: 105, parent: 10)], apps: apps, now: 200)
    #expect(rows.first?.cpu == 20)
    let next = sampler.sample([10: reading(24)], apps: apps, now: 300)
    #expect(next.first?.cpu == 0)
    #expect(next.first?.bytes == 100)
  }

  @Test func invalidOrMissingCountersResetTheBaseline() {
    var sampler = PulseProcesses()
    _ = sampler.sample([10: reading(100, system: 9)], apps: [:], now: 100)
    #expect(sampler.sample([10: reading(120, system: 8)], apps: [:], now: 200).first?.cpu == nil)
    #expect(sampler.sample([10: reading(110, system: 9)], apps: [:], now: 300).first?.cpu == nil)
    #expect(sampler.sample([10: reading(130, system: 9)], apps: [:], now: 300).first?.cpu == nil)
    #expect(sampler.sample([:], apps: [:], now: 400).isEmpty)
    #expect(sampler.sample([10: reading(140, system: 9)], apps: [:], now: 500).first?.cpu == nil)
  }

  @Test func powerSharesRequireTwoComparableReadingsAndPositiveMeasuredEnergy() {
    var sampler = PulseProcesses()
    let apps: [Int32: String] = [10: "Editor"]
    let initial: [Int32: PulseProcesses.Reading] = [
      10: reading(10, energy: 20), 11: reading(12, parent: 10, energy: 4),
      12: reading(7, energy: 8),
    ]
    let cold = sampler.sample(initial, apps: apps, now: 100)
    #expect(cold.allSatisfy { $0.power == nil })
    let idle = sampler.sample(initial, apps: apps, now: 200)
    #expect(idle.allSatisfy { $0.power == nil })
    let active = sampler.sample(
      [
        10: reading(11, energy: 25), 11: reading(18, parent: 10, energy: 14),
        12: reading(8, energy: 13), 13: reading(200, energy: 180),
      ], apps: apps, now: 300)
    #expect(active.first { $0.id == 10 }?.power == 75)
    #expect(active.first { $0.id == 12 }?.power == 25)
    #expect(active.first { $0.id == 13 }?.power == nil)
    let reset = sampler.sample(
      [
        10: reading(22, energy: 1), 12: reading(12, energy: 17),
        13: reading(210, start: 320, energy: 500),
      ], apps: apps, now: 400)
    #expect(reset.first { $0.id == 10 }?.power == nil)
    #expect(reset.first { $0.id == 12 }?.power == 100)
    #expect(reset.first { $0.id == 13 }?.power == nil)
  }

  @Test func registeredHelpersRequireMatchingBundleAndAncestry() {
    var sampler = PulseProcesses()
    let rows = sampler.sample(
      [
        10: reading(0), 11: reading(0, parent: 10), 12: reading(0, parent: 11),
        13: reading(0, parent: 10), 14: reading(0),
      ],
      apps: [10: "App", 11: "Renderer", 13: "Tool", 14: "Independent"],
      now: 10,
      bundles: [10: "test.app", 11: "test.app.renderer", 13: "test.apple", 14: "test.app.menu"],
      accessories: [11, 13, 14])
    #expect(rows.map(\.id).sorted() == [10, 13, 14])
    #expect(rows.first { $0.id == 10 }?.helpers == 2)
    #expect(rows.first { $0.id == 10 }?.bytes == 300)
  }

  private var examples: [PulseProcess] {
    [
      .init(id: 32, name: "Zulu", bytes: 50, cpu: nil, power: 40, start: 1),
      .init(id: 19, name: "Bravo", bytes: 80, cpu: 15, power: nil, start: 4),
      .init(id: 25, name: "Alpha", bytes: 20, cpu: 31, power: 60, start: 7),
    ]
  }

  @Test func metricsSortBothWaysAndUnknownAlwaysComesLast() {
    var order = PulseProcessOrder()
    #expect(order.rows(examples).map(\.id) == [19, 32, 25])
    order.sort(by: .memory)
    #expect(order.rows(examples).map(\.id) == [25, 32, 19])
    order.sort(by: .cpu)
    #expect(order.rows(examples).map(\.id) == [25, 19, 32])
    order.sort(by: .cpu)
    #expect(order.rows(examples).map(\.id) == [19, 25, 32])
    order.sort(by: .power)
    #expect(order.rows(examples).map(\.id) == [25, 32, 19])
    order.sort(by: .power)
    #expect(order.rows(examples).map(\.id) == [32, 25, 19])
    order.sort(by: .pid)
    #expect(order.rows(examples).map(\.id) == [19, 25, 32])
    order.sort(by: .pid)
    #expect(order.rows(examples).map(\.id) == [32, 25, 19])
    order.sort(by: .name)
    #expect(order.rows(examples).map(\.id) == [25, 19, 32])
    order.sort(by: .name)
    #expect(order.rows(examples).map(\.id) == [32, 19, 25])
  }

  @Test func searchKeepsMatchingServiceTotalsAndFindsIndividualHelpers() {
    let order = PulseProcessOrder()
    let service = PulseProcess(
      id: 32, name: "Test Server", bytes: 150, cpu: nil, start: 1, members: examples)
    let result = order.rows([service], search: " server ")
    #expect(result == [service])
    #expect(result.first?.isExecutableGroup == true)
    #expect(order.rows([service], search: "bravo") == [examples[1]])
    #expect(order.rows([service], search: "25") == [examples[2]])
    #expect(order.rows([service], search: "Missing").isEmpty)
  }

  @Test func searchRespectsPinsAndRecycledIDsAreNeverPinned() {
    var order = PulseProcessOrder()
    let original = examples[2]
    order.togglePin(original)
    #expect(order.rows(examples).first?.id == 25)
    #expect(order.rows(examples, search: "  Lu ").map(\.id) == [32])
    #expect(order.rows(examples, search: "2").map(\.id) == [25, 32])
    #expect(order.rows(examples, search: "unmatched").isEmpty)
    var reused = examples
    reused[2].start += 1
    #expect(order.rows(reused).first?.id == 19)
    order.togglePin(original)
    #expect(order.rows(examples).first?.id == 19)
  }

  @Test func quitExcludesSystemProcessesFinderSelfAndChangedIdentities() {
    var app = PulseProcess(
      id: 23, name: "Editor", bytes: 0, cpu: nil, start: 7, category: .app, bundleID: "test.editor")
    #expect(app.matches(startTime: 7, identifier: "test.editor"))
    #expect(!app.matches(startTime: 8, identifier: "test.editor"))
    #expect(!app.matches(startTime: 7, identifier: "test.other"))
    #expect(!app.matches(startTime: nil, identifier: "test.editor"))
    #expect(app.allowsQuit(ownPID: 33, regular: true))
    #expect(!app.allowsQuit(ownPID: 23, regular: true))
    #expect(!app.allowsQuit(ownPID: 33, regular: false))
    app.category = .system
    #expect(!app.allowsQuit(ownPID: 33, regular: true))
    app.category = .app
    app.bundleID = "com.apple.finder"
    #expect(!app.allowsQuit(ownPID: 33, regular: true))
  }
}
