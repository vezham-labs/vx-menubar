import Darwin
import Foundation

struct PulseAIActivity: Sendable {
  struct Sample: Sendable {
    let name: String
    let start: UInt64
    let user: UInt64
    let system: UInt64
  }

  private static let clients = [
    "codex": "Codex", "claude": "Claude", "opencode": "OpenCode", "gemini": "Gemini",
    "aider": "Aider", "cursor-agent": "Cursor", "copilot": "Copilot", "ollama": "Ollama",
    "chatgpt": "ChatGPT", "codex-exec": "Codex",
  ]
  private var previous = [Int32: Sample]()
  private var lastTick: UInt64?

  mutating func update(_ processes: [Int32: Sample], tick: UInt64) -> [String] {
    defer {
      previous = processes
      lastTick = tick
    }
    guard let lastTick, tick > lastTick else { return [] }
    var active = Set<String>()
    for (pid, sample) in processes {
      guard let name = Self.clients[sample.name.lowercased()],
        let previous = previous[pid], sample.start == previous.start, sample.name == previous.name,
        sample.user >= previous.user, sample.system >= previous.system
      else { continue }
      let work = Double(sample.user - previous.user) + Double(sample.system - previous.system)
      // vx-bot/NOTE: Desktop clients do background rendering even while idle.
      let threshold = sample.name.first?.isUppercase == true ? 0.08 : 0.002
      if work / Double(tick - lastTick) >= threshold { active.insert(name) }
    }
    return active.sorted()
  }

  // vx-bot/NOTE: Sample only process names and CPU counters. No command lines,
  // request contents, task files or output are needed for this estimate.
  mutating func sample() -> [String] {
    let count = proc_listallpids(nil, 0)
    guard count > 0 else { return [] }
    var ids = [Int32](repeating: 0, count: Int(count) + 128)
    let copied = ids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
    guard copied > 0 else { return [] }
    var matching = [Int32: Sample]()
    var buffer = [UInt8](repeating: 0, count: 128)
    for pid in ids.prefix(Int(copied)) where pid > 1 {
      let size = buffer.withUnsafeMutableBytes { proc_name(pid, $0.baseAddress, UInt32($0.count)) }
      guard size > 0 else { continue }
      let name = String(decoding: buffer.prefix(Int(size)), as: UTF8.self)
      guard Self.clients[name.lowercased()] != nil, let usage = PulseProcesses.usage(pid) else {
        continue
      }
      matching[pid] = Sample(
        name: name, start: usage.ri_proc_start_abstime, user: usage.ri_user_time,
        system: usage.ri_system_time)
    }
    return update(matching, tick: mach_absolute_time())
  }
}

actor PulseAIReader {
  private var activity = PulseAIActivity()
  func sample() -> [String] { activity.sample() }
}
