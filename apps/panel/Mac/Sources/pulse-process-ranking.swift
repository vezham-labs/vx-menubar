import Foundation

// vx-bot/NOTE: Rank whole groups once on the sampling actor. The full sample
// remains available to search, individual PID inspection and energy accounting.
struct PulseProcessRanking: Sendable {
  private struct Peak: Sendable {
    var cpu = 0.0
    var power = 0.0

    mutating func include(_ other: Self) {
      cpu = max(cpu, other.cpu)
      power = max(power, other.power)
    }
  }

  private struct Sample: Sendable {
    let time: ContinuousClock.Instant
    let active: [PulseProcess.Identity: Peak]
  }

  private var samples = [Sample]()
  let limit: Int

  init(limit: Int = 100) {
    self.limit = max(0, limit)
  }

  mutating func update(_ rows: inout [PulseProcess], at now: ContinuousClock.Instant) {
    // A short window keeps a busy task visible between intermittent bursts.
    // Peaks avoid adding the same system report twice during a session refresh.
    // Keep five typical 1.2 s updates. Only the current rows are eligible,
    // and only their live values are displayed, even if an update runs late.
    samples.removeAll { now < $0.time || now - $0.time >= .seconds(6) }
    var active = [PulseProcess.Identity: Peak]()
    for row in rows {
      let cpu = row.cpu ?? 0
      let power = row.powerScore ?? 0
      let peak = Peak(
        cpu: cpu.isFinite ? max(0, cpu) : 0, power: power.isFinite ? max(0, power) : 0)
      if peak.cpu > 0 || peak.power > 0 { active[row.identity] = peak }
    }
    samples.append(Sample(time: now, active: active))
    for sample in samples.dropLast() {
      for (key, peak) in sample.active {
        active[key, default: Peak()].include(peak)
      }
    }

    let memory = PulseProcessOrder()
    let largest = rows.indices.sorted { memory.precedes(rows[$0], rows[$1]) }.prefix(limit)
    let busy = rows.indices.compactMap { index in
      active[rows[index].identity].map { (index, $0) }
    }.sorted { lhs, rhs in
      if lhs.1.cpu != rhs.1.cpu { return lhs.1.cpu > rhs.1.cpu }
      if lhs.1.power != rhs.1.power { return lhs.1.power > rhs.1.power }
      return memory.precedes(rows[lhs.0], rows[rhs.0])
    }.prefix(limit)
    for i in rows.indices { rows[i].inOverview = false }
    for i in largest { rows[i].inOverview = true }
    for (i, _) in busy { rows[i].inOverview = true }

    // vx-bot/NOTE: A measured zero can tie at the activity cutoff on a quiet Mac.
    // Rank those ties independently of memory so overlap still counts only once.
    guard busy.count < limit else { return }
    let quiet = rows.indices.filter { index in
      let row = rows[index]
      return active[row.identity] == nil && row.cpu == 0 && row.powerScore == 0
        && !row.partialPowerScore && !row.memoryPending
        && row.members.allSatisfy { $0.cpu == 0 && $0.powerScore == 0 }
    }.sorted { rows[$0].displayedPID > rows[$1].displayedPID }
    for i in quiet.prefix(limit - busy.count) { rows[i].inOverview = true }
  }
}

extension PulseProcessOrder {
  func visibleGroups(
    _ processes: [PulseProcess], filtered: Bool, selected: PulseProcess.Identity?
  ) -> [PulseProcess] {
    guard filtered else { return processes }
    return processes.filter {
      $0.inOverview || $0.identity == selected || pins.contains($0.identity)
    }
  }
}
