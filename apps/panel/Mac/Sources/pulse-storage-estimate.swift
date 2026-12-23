import Foundation
import Synchronization

// vx-bot/NOTE: Asking macOS what it can make available can block for tens
// of milliseconds. Sample it separately from the CPU and disk counters.
struct PulseStorageEstimate: Sendable {
  private static let cache = Mutex(PulseSystemReport<Self>.Cache(interval: .seconds(30)))

  private let total: UInt64
  private let free: UInt64
  private let important: UInt64
  private let measured: ContinuousClock.Instant

  init?(total: Int?, free: Int?, important: Int64?, at now: ContinuousClock.Instant = .now) {
    guard let total, let free, let important, free >= 0, important > free, important <= total else {
      return nil
    }
    self.total = UInt64(total)
    self.free = UInt64(free)
    self.important = UInt64(important)
    measured = now
  }

  func available(total: UInt64, free: UInt64) -> UInt64 {
    guard self.total == total, free < important else { return free }
    // vx-bot/NOTE: Count new writes immediately. If macOS has already freed
    // some of the estimated space, never count those bytes a second time.
    return min(important, free + (important - self.free))
  }

  static func current() -> Self? {
    cache.withLock { state in
      let now = ContinuousClock.now
      if state.begin(at: now) {
        Task.detached(priority: .utility) {
          let values = try? URL(filePath: "/").resourceValues(forKeys: [
            .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
          ])
          let estimate = Self(
            total: values?.volumeTotalCapacity, free: values?.volumeAvailableCapacity,
            important: values?.volumeAvailableCapacityForImportantUsage)
          cache.withLock { $0.finish(estimate, at: .now, retryAfter: .seconds(30)) }
        }
      }
      guard let value = state.value, now - value.measured < .seconds(60) else { return nil }
      return value
    }
  }
}
