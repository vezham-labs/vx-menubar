import Combine
import Foundation

@MainActor
final class PulseModel: ObservableObject {
  @Published private(set) var frame: PulseFrame?
  private(set) var history = PulseHistory()
  private(set) var job: Task<Void, Never>?
  enum Surface { case menu, dashboard }
  private var surfaces = Set<Surface>()
  var isPresented: Bool { surfaces.contains(.menu) }
  private var health: (label: String, recorded: ContinuousClock.Instant)?
  let tools = PulseTools()

  func recentHealth(at now: ContinuousClock.Instant = .now) -> String? {
    guard let health, health.recorded.duration(to: now) < .seconds(60) else { return nil }
    return health.label
  }

  private let read: (@Sendable () async -> PulseFrame)?

  init(read: (@Sendable () async -> PulseFrame)? = nil) {
    self.read = read
  }

  func start(_ surface: Surface = .menu) {
    surfaces.insert(surface)
    guard job == nil else { return }
    health = nil
    job = Task { [weak self, read] in
      // vx-bot/NOTE: A fresh sampler prevents deltas across sleep or closed menus.
      let sampler = PulseSampler()
      var cadence = PulseCadence()
      while !Task.isCancelled {
        let start = ContinuousClock.now
        let sample: PulseFrame
        if let read { sample = await read() } else { sample = await sampler.read() }
        guard let self, !Task.isCancelled else { return }
        self.history.append(sample)
        self.publish(sample)
        let next = cadence.next(started: start, finished: .now)
        do {
          if read == nil {
            for tick in cadence.cpuProbes(after: start, before: next) {
              guard tick > .now else { continue }
              try await Task.sleep(until: tick, clock: .continuous)
              guard ContinuousClock.now + .milliseconds(50) < next else { break }
              let probe = await sampler.readProbe()
              try Task.checkCancellation()
              self.refreshCPU(probe.cpu, sessions: probe.sessions)
            }
          }
          try await Task.sleep(until: next, clock: .continuous)
        } catch { return }
      }
    }
  }

  private func publish(_ sample: PulseFrame) {
    health = sample.health.map { ($0.summary, .now) }
    frame = sample
  }

  // Publish session changes on the existing CPU ticks without advancing
  // sensor history or starting another dashboard timer.
  func refreshCPU(_ cpu: PulseSnapshot.CPU, sessions: [PulseProcess]? = nil) {
    guard var sample = frame else { return }
    let previous = sample.health
    sample.snapshot.cpu = cpu
    if let sessions { sample.processes = sessions }
    if sessions != nil || sample.health != previous { publish(sample) }
  }

  func stop(_ surface: Surface = .menu) {
    surfaces.remove(surface)
    guard surfaces.isEmpty else { return }
    shutdown()
  }

  func shutdown() {
    surfaces.removeAll()
    job?.cancel()
    job = nil
    frame = nil
    history = PulseHistory()
  }
}

// Anchor refreshes to the previous deadline. Small scheduling delays then cancel
// out, while a late wake or slow sample cannot trigger a burst of short readings.
struct PulseCadence {
  private var deadline: ContinuousClock.Instant?

  func cpuProbes(after start: ContinuousClock.Instant, before next: ContinuousClock.Instant)
    -> [ContinuousClock.Instant]
  {
    guard next - start >= .seconds(1) else { return [] }
    return (1...3).reversed().map { next - PulseCPUWindow.stride * $0 }
  }

  mutating func next(
    started: ContinuousClock.Instant, finished: ContinuousClock.Instant
  ) -> ContinuousClock.Instant {
    let target =
      deadline.map { max($0 + PulseCPUWindow.stride * 4, started + .seconds(1)) }
      ?? (started + .milliseconds(350))
    let next = max(target, finished + .milliseconds(50))
    deadline = next
    return next
  }
}
