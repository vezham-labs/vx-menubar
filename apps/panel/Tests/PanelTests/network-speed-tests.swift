import Testing

@testable import Panel

@Suite struct NetworkSpeedTests {
  private typealias Counters = NetworkSpeedSampler.Counters

  @Test func ratesUseActualTimeAndSubtractBeforeConvertingLargeCounters() {
    var sampler = NetworkSpeedSampler()
    let now = ContinuousClock.now
    let base = UInt64.max - 10_000
    let initial = Counters(interface: 7, received: base, sent: base)
    #expect(sampler.update(initial, at: now) == nil)
    let next = Counters(interface: 7, received: base + 375, sent: base + 15)
    let speed = sampler.update(next, at: now + .milliseconds(1_500))
    #expect(speed == NetworkSpeed(download: 250, upload: 10))
    #expect(sampler.update(next, at: now + .seconds(2)) == NetworkSpeed(download: 0, upload: 0))
  }

  @Test func changesAndDisconnectsResetBothDirections() {
    let now = ContinuousClock.now
    var sampler = NetworkSpeedSampler()
    let wifi = Counters(interface: 7, received: 10, sent: 20)
    let wired = Counters(interface: 8, received: 500, sent: 600)
    #expect(sampler.update(wifi, at: now) == nil)
    #expect(sampler.update(wired, at: now + .seconds(1)) == nil)
    #expect(sampler.update(nil, at: now + .seconds(2)) == nil)
    #expect(sampler.update(wired, at: now + .seconds(3)) == nil)
    let reset = Counters(interface: 8, received: 510, sent: 1)
    #expect(sampler.update(reset, at: now + .seconds(4)) == nil)
    #expect(sampler.update(wired, at: now + .seconds(5)) == nil)
    #expect(sampler.update(wired, at: now + .seconds(6)) == NetworkSpeed(download: 0, upload: 0))
  }

  @Test func duplicateTicksAndWakeFromSleepDoNotCreateSpikes() {
    let now = ContinuousClock.now
    var sampler = NetworkSpeedSampler()
    let initial = Counters(interface: 1, received: 1, sent: 12)
    let wake = Counters(interface: 1, received: 4_500_000, sent: 10_000)
    #expect(sampler.update(initial, at: now) == nil)
    #expect(sampler.update(initial, at: now) == nil)
    #expect(sampler.update(wake, at: now + .seconds(600)) == nil)
    let next = Counters(interface: 1, received: 4_501_500, sent: 11_000)
    let speed = sampler.update(next, at: now + .milliseconds(600_500))
    #expect(speed == NetworkSpeed(download: 3_000, upload: 2_000))
  }

  @Test func compactTextUsesDecimalBytesAndPromotesRoundedUnits() {
    let idle = NetworkSpeed(download: 0, upload: 999)
    #expect(idle.downloadText == "0 B/s")
    #expect(idle.uploadText == "999 B/s")
    let normal = NetworkSpeed(download: 1_234_000, upload: 842_000)
    #expect(normal.downloadText == "1.2 MB/s")
    #expect(normal.uploadText == "842 KB/s")
    let large = NetworkSpeed(download: 999_500, upload: 1_120_000_000)
    #expect(large.downloadText == "1.0 MB/s")
    #expect(large.uploadText == "1.1 GB/s")
  }
}
