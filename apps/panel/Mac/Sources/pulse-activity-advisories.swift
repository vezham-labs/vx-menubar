import Foundation

extension PulseFrame {
  // vx-bot/NOTE: Only report the leading group for each sustained condition.
  // Do not describe a relative energy share as an absolute power reading.
  func activityAdvisories(cpuHigh: Bool) -> [String] {
    var notes = [String]()
    if cpuHigh { notes.append(PulseCPUAdvisory.message) }
    let busiest = processes.lazy.filter(\.sustainedCPU).max { ($0.cpu ?? 0) < ($1.cpu ?? 0) }
    let drain = processes.lazy.filter(\.sustainedDrain).max { ($0.power ?? 0) < ($1.power ?? 0) }
    var shown = Set<PulseProcess.Identity>()
    for row in [busiest, drain].compactMap({ $0 }) {
      if shown.insert(row.identity).inserted, let summary = row.activitySummary {
        notes.append(row.name + " · " + summary)
      }
    }
    return notes
  }
}
