import Testing

@testable import Panel

struct PulseProcessesTests {
  private func reading(
    _ user: UInt64, system: UInt64 = 0, start: UInt64 = 5, parent: Int32 = 1, bytes: UInt64 = 100
  ) -> PulseProcesses.Reading {
    .init(parent: parent, name: "worker", start: start, bytes: bytes, user: user, system: system)
  }

  @Test func groupsDescendantsAndAllowsMulticoreCPU() {
    var sampler = PulseProcesses()
    let apps: [Int32: String] = [10: "Editor"]
    let first = sampler.sample(
      [10: reading(5), 11: reading(10, parent: 10), 12: reading(0, parent: 11)],
      apps: apps, now: 100)
    #expect(first == [PulseProcess(id: 10, name: "Editor", bytes: 300, cpu: nil)])
    let second = sampler.sample(
      [10: reading(85, system: 10), 11: reading(65, parent: 10), 12: reading(5, parent: 11)],
      apps: apps, now: 200)
    #expect(second == [PulseProcess(id: 10, name: "Editor", bytes: 300, cpu: 150)])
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
        PulseProcess(id: 10, name: "Terminal", bytes: 100, cpu: nil),
        PulseProcess(id: 11, name: "Editor", bytes: 200, cpu: nil),
        PulseProcess(id: 13, name: "worker", bytes: 100, cpu: nil),
        PulseProcess(id: 14, name: "worker", bytes: 100, cpu: nil),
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
}
