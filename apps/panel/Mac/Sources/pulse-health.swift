import Foundation

// vx-bot/NOTE: Each sample starts at 100. Keep the explanation and score
// together so the tile, header and details always describe the same reading.
struct PulseHealth: Sendable, Equatable {
  struct Factor: Sendable, Equatable {
    let name: String
    let points: Int
  }
  let factors: [Factor]
  var score: Int { max(0, 100 - factors.reduce(0) { $0 + $1.points }) }
  var label: String {
    switch score {
    case 85...: "excellent"
    case 65...: "good"
    case 45...: "fair"
    default: "needs attention"
    }
  }
  var summary: String { "\(score) · \(label)" }
  var explanation: String {
    if factors.isEmpty { return "No issues in the current readings." }
    return factors.map { "\($0.name) −\($0.points)" }.joined(separator: " · ")
  }

  init?(_ sample: PulseSnapshot) {
    guard let cpu = sample.cpu?.usage, (0...100).contains(cpu),
      let memory = sample.memory, let pressure = memory.pressure,
      let disk = sample.startupDisk, disk.used <= disk.total
    else { return nil }
    var deductions = [Factor]()
    func add(_ name: String, _ points: Int) {
      deductions.append(Factor(name: name, points: points))
    }
    // A nearly full large drive can still have ample space for updates.
    if disk.free < 30_000_000_000 && disk.free <= disk.total / 10 {
      add("low disk space", 20)
    } else if disk.free < 50_000_000_000 && disk.free <= disk.total / 5 {
      add("limited disk space", 10)
    }
    switch pressure {
    case "critical": add("critical memory pressure", 20)
    case "warn": add("memory pressure", 10)
    case "normal": break
    default: return nil
    }
    // Apply cutoffs to the measured load before rounding it for the compact tile.
    if cpu > 50 { add("CPU load", cpu >= 85 ? 20 : 10) }
    if let battery = sample.batteries?.first {
      if let cycles = battery.cycleCount, cycles >= 1000 { add("battery cycles", 10) }
      if let capacity = battery.capacity, (1..<80).contains(capacity) {
        add("battery capacity", 10)
      }
    }
    if let temperature = sample.thermal?.cpuTemp, temperature.isFinite, temperature > 85 {
      add("CPU temperature", temperature > 95 ? 20 : 10)
    }
    factors = deductions
  }
}
