import Testing

@testable import Panel

struct PulseProcessSelectionTests {
  @Test func compactRowsMatchTheFullSortWithTiesMissingReadingsAndPins() {
    var processes = [PulseProcess]()
    for id in 1...37 {
      processes.append(
        PulseProcess(
          id: Int32(id), name: "Worker \(id % 4)", bytes: UInt64(id % 5),
          cpu: id.isMultiple(of: 3) ? nil : Double(id % 6),
          power: id.isMultiple(of: 2) ? nil : Double(id % 3),
          powerScore: id.isMultiple(of: 4) ? nil : Double(id % 7), start: UInt64(id)))
    }

    for field in [PulseProcessOrder.Field.memory, .cpu, .power, .powerScore, .pid, .name] {
      var order = PulseProcessOrder(field: field)
      for pinned in [false, true] {
        if pinned {
          for row in processes.suffix(4) { order.togglePin(row) }
          order.pins.insert(.init(pid: 3, start: 999))
        }
        for _ in 0..<2 {
          let sorted = order.rows(processes)
          for limit in [0, 1, 3, 5, 40] {
            let compact = order.compactRows(processes, limit: limit)
            #expect(compact == Array(sorted.prefix(limit)))
          }
          order.sort(by: field)
        }
      }
    }
  }

  @Test func sharedSessionParentsAreResolvedBeforeStandaloneToolsAreCombined() {
    typealias Reading = PulseProcesses.Reading
    func tool(start: UInt64) -> Reading {
      Reading(
        parent: 1, name: "worker", start: start, bytes: 10, user: 0, system: 0,
        ownerID: 501, executable: "/tmp/worker", startedMicros: start)
    }
    let groups = PulseProcessGroups(
      readings: [10: tool(start: 1), 11: tool(start: 2), 12: tool(start: 3)],
      apps: [10: "App"], bundles: [:], accessories: [], appPaths: [:],
      sessions: [
        20: .init(parent: 10, started: 4), 21: .init(parent: 10, started: 5),
        22: .init(parent: 12, started: 6),
      ])
    #expect(groups.owner(of: 20) == 10)
    #expect(groups.owner(of: 21) == 10)
    #expect(groups.owner(of: 12) == 11)
    #expect(groups.owner(of: 22) == 22)
  }
}
