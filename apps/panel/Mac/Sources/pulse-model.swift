import Combine
import Foundation

@MainActor
final class PulseModel: ObservableObject {
  @Published private(set) var frame: PulseFrame?
  private(set) var history = PulseHistory()
  private(set) var job: Task<Void, Never>?
  var isPresented: Bool { job != nil }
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

  func start() {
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
        self.health = sample.health.map { ($0.summary, .now) }
        self.history.append(sample)
        self.frame = sample
        let next = cadence.next(started: start, finished: .now)
        do {
          try await Task.sleep(until: next, clock: .continuous)
        } catch { return }
      }
    }
  }

  func stop() {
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

  mutating func next(
    started: ContinuousClock.Instant, finished: ContinuousClock.Instant
  ) -> ContinuousClock.Instant {
    let target =
      deadline.map { max($0 + .milliseconds(1200), started + .seconds(1)) }
      ?? (started + .milliseconds(350))
    let next = max(target, finished + .milliseconds(50))
    deadline = next
    return next
  }
}
