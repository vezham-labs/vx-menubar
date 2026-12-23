import Darwin
import Foundation
import IOKit

// vx-bot/NOTE: Only full dashboard samples read the drives. CPU probes between
// them must leave the disk baseline and elapsed time alone.
struct PulseNativeCounters: Sendable {
  struct Core: Sendable {
    let busy: UInt64
    let idle: UInt64
  }

  struct Drive: Sendable {
    let read: UInt64
    let written: UInt64
  }

  let time: ContinuousClock.Instant
  let cores: [Core]
  let drives: [UInt64: Drive]

  static func sample(includeDrives: Bool) -> Self {
    Self(time: .now, cores: processorTicks(), drives: includeDrives ? driveBytes() : [:])
  }

  private static func processorTicks() -> [Core] {
    let host = mach_host_self()
    defer { mach_port_deallocate(mach_task_self_, host) }
    var count: natural_t = 0
    var length: mach_msg_type_number_t = 0
    var buffer: processor_info_array_t?
    guard
      host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &count, &buffer, &length) == KERN_SUCCESS,
      let buffer
    else { return [] }
    defer {
      vm_deallocate(
        mach_task_self_, vm_address_t(bitPattern: buffer),
        vm_size_t(Int(length) * MemoryLayout<integer_t>.stride))
    }
    let stride = Int(CPU_STATE_MAX)
    guard Int(length) >= Int(count) * stride else { return [] }
    return (0..<Int(count)).map { index in
      func ticks(_ state: Int32) -> UInt64 {
        UInt64(UInt32(bitPattern: buffer[index * stride + Int(state)]))
      }
      return Core(
        busy: ticks(CPU_STATE_USER) + ticks(CPU_STATE_SYSTEM) + ticks(CPU_STATE_NICE),
        idle: ticks(CPU_STATE_IDLE))
    }
  }

  private static func driveBytes() -> [UInt64: Drive] {
    var iterator: io_iterator_t = 0
    guard
      IOServiceGetMatchingServices(
        kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator) == KERN_SUCCESS
    else { return [:] }
    defer { IOObjectRelease(iterator) }
    var drives = [UInt64: Drive]()
    while case let device = IOIteratorNext(iterator), device != IO_OBJECT_NULL {
      defer { IOObjectRelease(device) }
      var id: UInt64 = 0
      guard IORegistryEntryGetRegistryEntryID(device, &id) == KERN_SUCCESS,
        let stats = IORegistryEntryCreateCFProperty(
          device, "Statistics" as CFString, kCFAllocatorDefault, 0
        )?.takeRetainedValue() as? [String: NSNumber],
        let read = stats["Bytes (Read)"], let written = stats["Bytes (Write)"]
      else { continue }
      drives[id] = Drive(read: read.uint64Value, written: written.uint64Value)
    }
    return drives
  }

  private func interval(since previous: Self?) -> Double? {
    guard let previous else { return nil }
    let duration = previous.time.duration(to: time)
    guard duration > .zero, duration <= .seconds(6) else { return nil }
    return duration / .seconds(1)
  }

  func continuesCPU(from previous: Self) -> Bool {
    interval(since: previous) != nil && cores.count == previous.cores.count
      && zip(cores, previous.cores).allSatisfy { $0.busy >= $1.busy && $0.idle >= $1.idle }
  }

  func cpuUsage(since previous: Self?) -> (usage: Double, perCore: [Double])? {
    guard let previous, continuesCPU(from: previous) else { return nil }
    var percentages = [Double]()
    var busy = 0.0
    var total = 0.0
    for (current, prior) in zip(cores, previous.cores) {
      let active = Double(current.busy - prior.busy)
      let ticks = active + Double(current.idle - prior.idle)
      busy += active
      total += ticks
      percentages.append(ticks > 0 ? 100 * active / ticks : 0)
    }
    return total > 0 ? (100 * busy / total, percentages) : nil
  }

  func diskIO(since previous: Self?) -> PulseSnapshot.IO? {
    guard let previous, let seconds = interval(since: previous) else { return nil }
    var read = 0.0
    var written = 0.0
    var matched = false
    // vx-bot/NOTE: Hot-plugged or reset drives need their own fresh baseline.
    for (id, current) in drives {
      guard let prior = previous.drives[id], current.read >= prior.read,
        current.written >= prior.written
      else { continue }
      read += Double(current.read - prior.read)
      written += Double(current.written - prior.written)
      matched = true
    }
    guard matched else { return nil }
    return .init(readRate: read / seconds / 1_000_000, writeRate: written / seconds / 1_000_000)
  }
}

// Use one measured interval for total activity and every per-core bar.
// Keep two dashboard intervals of tick counters while Pulse is open.
struct PulseCPUWindow {
  static let stride = Duration.milliseconds(300)
  private var samples = [PulseNativeCounters]()

  mutating func append(_ current: PulseNativeCounters) -> (usage: Double, perCore: [Double])? {
    if let last = samples.last, !current.continuesCPU(from: last) {
      samples.removeAll(keepingCapacity: true)
    }
    let tolerance = Self.stride / 2
    let extendedStart = current.time - Self.stride * 8
    samples.removeAll { $0.time < extendedStart - tolerance }
    defer { samples.append(current) }

    if let filtered = medianLoad(endingAt: current) { return filtered }

    let steadyStart = current.time - Self.stride * 6
    let steady = current.cpuUsage(since: samples.first { $0.time >= steadyStart - tolerance })
    // Compare one and two dashboard intervals. Require both baselines after
    // opening or waking so a partial window cannot trigger a rapid transition.
    let recentStart = current.time - Self.stride * 4
    guard let steady, let first = samples.first, first.time <= extendedStart + tolerance,
      let baseline = samples.first(where: { $0.time >= recentStart - tolerance }),
      baseline.time <= recentStart + tolerance,
      let recent = current.cpuUsage(since: baseline), let extended = current.cpuUsage(since: first)
    else { return steady }

    // A 15 percentage point swing distinguishes a sharp change from jitter.
    // Catch the onset of a burst early and let a steep decline settle over
    // the longer window. A sustained load always returns to the steady window.
    let swing = recent.usage - extended.usage
    if swing <= -15 { return extended }
    if swing >= 15 && steady.usage <= 50 { return recent }
    return steady
  }

  // Compare overlapping 1.2 s measurements across the last two refreshes.
  // A single noisy interval shouldn't switch the score back and forth.
  // Keep the adaptive path for steep swings, missed probes and warm-up.
  private func medianLoad(endingAt current: PulseNativeCounters) -> (
    usage: Double, perCore: [Double]
  )? {
    guard samples.count == 8 else { return nil }
    let points = samples + [current]
    let readings = (0...4).compactMap { index -> (usage: Double, perCore: [Double])? in
      let start = points[index]
      let end = points[index + 4]
      let elapsed = end.time - start.time
      guard abs((elapsed - Self.stride * 4) / Self.stride) <= 0.5 else { return nil }
      return end.cpuUsage(since: start)
    }
    guard readings.count == 5 else { return nil }
    let loads = readings.map { $0.usage }
    guard let low = loads.min(), let high = loads.max(), high - low < 35 else { return nil }
    return readings.suffix(3).sorted { $0.usage < $1.usage }[1]
  }
}
