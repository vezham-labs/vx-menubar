import Foundation

extension PulseProcess {
  var sustainedCPU: Bool { (cpuDuration ?? .zero) >= .seconds(300) }
  var sustainedDrain: Bool { (drainDuration ?? .zero) >= .seconds(30) }

  var activitySummary: String? {
    var lines = [String]()
    if sustainedCPU, let cpuDuration {
      lines.append("At least 100% CPU for \(Self.elapsed(cpuDuration)).")
    }
    if sustainedDrain, let drainDuration {
      lines.append("At least 35% of measured process energy for \(Self.elapsed(drainDuration)).")
    }
    return lines.isEmpty ? nil : lines.joined(separator: " ")
  }

  private static func elapsed(_ duration: Duration) -> String {
    let seconds = duration.components.seconds
    return seconds < 60 ? "\(seconds)s" : "\(seconds / 60)m \(seconds % 60)s"
  }
}

struct PulseProcessActivity: Sendable {
  private struct Key: Hashable, Sendable {
    let identity: PulseProcess.Identity
    let owner: uid_t?
    let executable: String?
    let name: String
    let bundle: String?
    let protected: Bool
    let members: [PulseProcess.Identity]
  }

  private struct Observation: Sendable {
    let measured: ContinuousClock.Instant
    let cpuSince: ContinuousClock.Instant?
    let drainSince: ContinuousClock.Instant?
  }

  private var recent = [Key: Observation]()

  mutating func update(
    _ rows: inout [PulseProcess], readings: [Int32: PulseProcesses.Reading],
    at now: ContinuousClock.Instant, systemSampledAt: ContinuousClock.Instant?
  ) {
    var next = [Key: Observation]()
    func observe(_ row: inout PulseProcess) {
      row.cpuDuration = nil
      row.drainDuration = nil
      let cpu = row.cpu.map { $0.isFinite && $0 >= 100 } ?? false
      let drain = !row.isSystemSnapshot && row.power.map { (35...100).contains($0) } == true
      guard cpu || drain, row.id > 1, row.start > 0 else { return }

      let reading = readings[row.id]
      let measured: ContinuousClock.Instant
      if row.isSystemSnapshot {
        // vx-bot/NOTE: A reused system report must not extend the observed interval.
        guard reading == nil, let systemSampledAt, systemSampledAt <= now,
          now - systemSampledAt < .seconds(4)
        else { return }
        measured = systemSampledAt
      } else {
        guard reading?.start == row.start else { return }
        measured = now
      }

      // vx-bot/NOTE: The group and its main process share a PID. Keep their
      // histories separate, and restart the group if its membership changes.
      let key = Key(
        identity: row.identity, owner: reading?.ownerID, executable: reading?.executable,
        name: row.name, bundle: row.bundleID, protected: row.isSystemSnapshot,
        members: row.members.map(\.identity))
      var last = recent[key]
      if let prior = last, measured < prior.measured || measured - prior.measured > .seconds(3) {
        last = nil
      }
      let cpuSince = cpu ? last?.cpuSince ?? measured : nil
      let drainSince = drain ? last?.drainSince ?? measured : nil
      row.cpuDuration = cpuSince.map { measured - $0 }
      row.drainDuration = drainSince.map { measured - $0 }
      next[key] = Observation(measured: measured, cpuSince: cpuSince, drainSince: drainSince)
    }
    for index in rows.indices {
      observe(&rows[index])
      for member in rows[index].members.indices {
        observe(&rows[index].members[member])
      }
    }
    recent = next
  }
}
