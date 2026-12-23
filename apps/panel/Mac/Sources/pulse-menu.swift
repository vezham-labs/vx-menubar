import AppKit
import Darwin

struct PulseMenuSample: Sendable {
  let cpu: Double?
  let memory: Double?
}

struct PulseMenuSampler: Sendable {
  private var last: (Double, Double)?

  mutating func sample() -> PulseMenuSample {
    let host = mach_host_self()
    defer { mach_port_deallocate(mach_task_self_, host) }
    var cpu = host_cpu_load_info()
    var size = mach_msg_type_number_t(
      MemoryLayout.size(ofValue: cpu) / MemoryLayout<integer_t>.size)
    let capacity = Int(size)
    let ok = withUnsafeMutablePointer(to: &cpu) {
      $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
        host_statistics(host, HOST_CPU_LOAD_INFO, $0, &size)
      }
    }
    var load: Double?
    if ok == KERN_SUCCESS {
      let ticks = cpu.cpu_ticks
      load = update(
        busy: Double(ticks.0) + Double(ticks.1) + Double(ticks.3), idle: Double(ticks.2))
    }
    var memory = vm_statistics64()
    var length = mach_msg_type_number_t(
      MemoryLayout.size(ofValue: memory) / MemoryLayout<integer_t>.size)
    let count = Int(length)
    let result = withUnsafeMutablePointer(to: &memory) {
      $0.withMemoryRebound(to: integer_t.self, capacity: count) {
        host_statistics64(host, HOST_VM_INFO64, $0, &length)
      }
    }
    let used =
      Double(memory.active_count) + Double(memory.wire_count) + Double(memory.compressor_page_count)
    let percent =
      used * Double(getpagesize()) * 100 / Double(ProcessInfo.processInfo.physicalMemory)
    return PulseMenuSample(cpu: load, memory: result == KERN_SUCCESS ? min(percent, 100) : nil)
  }

  mutating func update(busy: Double, idle: Double) -> Double? {
    defer { last = (busy, idle) }
    guard let (b, i) = last, busy >= b, idle >= i else { return nil }
    let total = busy - b + idle - i
    guard total > 0 else { return nil }
    return 100 * (busy - b) / total
  }
}

extension NetworkSpeedDisplay {
  static func readings(
    _ sample: PulseMenuSample?, metric: PulseMetric, speed: NetworkSpeed?, withSpeed: Bool
  ) -> NSAttributedString {
    if metric == .none { return title(for: speed) }
    func value(_ v: Double?) -> String { v.map { String(format: "%.0f%%", $0) } ?? "—" }
    var rows = [String]()
    if metric != .memory { rows.append("CPU " + value(sample?.cpu)) }
    if metric != .processor { rows.append("RAM " + value(sample?.memory)) }
    if withSpeed {
      if rows.count == 1 { rows.append("") }
      rows[0] += "\t↓ " + (speed?.downloadText ?? "—")
      rows[1] += "\t↑ " + (speed?.uploadText ?? "—")
    }
    let style = NSMutableParagraphStyle()
    style.tabStops = [NSTextTab(textAlignment: .right, location: 115)]
    let multi = rows.count > 1
    if multi {
      style.minimumLineHeight = 10
      style.maximumLineHeight = 10
    }
    return NSAttributedString(
      string: rows.joined(separator: "\n"),
      attributes: [
        .font: NSFont.monospacedDigitSystemFont(ofSize: multi ? 9.5 : 12, weight: .medium),
        .paragraphStyle: style, .baselineOffset: multi ? -4.25 : 0.0,
      ])
  }
}
