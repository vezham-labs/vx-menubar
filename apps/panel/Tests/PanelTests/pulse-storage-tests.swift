import Foundation
import Testing

@testable import Panel

struct PulseStorageTests {
  @Test func importantCapacityIsAnEstimateOnlyWhenRealistic() {
    for amount: Int64? in [nil, -1, 0, 1, 4, 246] {
      #expect(PulseStorageEstimate(total: 245, free: 4, important: amount) == nil)
    }
    #expect(PulseStorageEstimate(total: 245, free: -1, important: 10) == nil)
    #expect(PulseStorageEstimate(total: nil, free: 4, important: 10) == nil)
    #expect(PulseStorageEstimate(total: 245, free: nil, important: 10) == nil)
    let disk = PulseSnapshot.Disk(mount: "/", total: 245, used: 241)
    #expect(disk.available == disk.free)
  }

  @Test func estimateTracksWritesWithoutDoubleCountingNewlyFreedSpace() throws {
    let measured = try #require(PulseStorageEstimate(total: 245, free: 4, important: 10))
    #expect(measured.available(total: 245, free: 4) == 10)
    #expect(measured.available(total: 245, free: 2) == 8)
    #expect(measured.available(total: 245, free: 6) == 10)
    #expect(measured.available(total: 245, free: 12) == 12)
    #expect(measured.available(total: 250, free: 6) == 6)
  }

  @Test func reclaimableBytesLeaveActualFreeSpaceAndHealthAlone() throws {
    let sample = PulseSnapshot.sample(usedGB: 241)
    var disk = try #require(sample.startupDisk)
    disk.estimate = PulseStorageEstimate(
      total: 245_000_000_000, free: 4_000_000_000, important: 51_000_000_000)
    let estimated = PulseSnapshot(
      uptime: nil, hardware: nil, cpu: sample.cpu, gpu: nil, memory: sample.memory,
      disks: [disk], diskIo: sample.diskIo, thermal: sample.thermal, batteries: nil)
    #expect(disk.free == 4_000_000_000)
    #expect(disk.available == 51_000_000_000)
    #expect(disk.isLowSpace)
    #expect(PulseHealth(estimated) == PulseHealth(sample))
    let frame = PulseFrame(
      snapshot: estimated, gpu: nil, speed: nil, connection: nil, thermalState: "normal",
      processes: [], activity: .init(camera: nil, microphone: nil))
    #expect(frame.storageHelp.contains("4.0 GB free now"))
    #expect(frame.storageHelp.contains("macOS may reclaim"))
    #expect(frame.storageHelp.contains("Read 5.3 MB/s · Write 1.2 MB/s"))
  }

  @Test func redBarMatchesTheLowSpaceScoreBoundaries() {
    func low(total: UInt64, free: UInt64) -> Bool {
      PulseSnapshot.Disk(mount: "/", total: total, used: total - free).isLowSpace
    }
    #expect(low(total: 100_000_000_000, free: 10_000_000_000))
    #expect(!low(total: 100_000_000_000, free: 10_000_000_001))
    #expect(low(total: 500_000_000_000, free: 29_999_999_999))
    #expect(!low(total: 500_000_000_000, free: 30_000_000_000))
    #expect(!low(total: 0, free: 0))
  }

  @Test func compactCaptionUsesTheBusiestDirectionAndDashboardShowsBoth() {
    let reads = PulseSnapshot.IO(readRate: 5.3, writeRate: 1.2)
    #expect(reads.caption(dashboard: false) == "read 5.3 MB/s")
    #expect(reads.caption(dashboard: true) == "read 5.3 MB/s · write 1.2 MB/s")
    let writes = PulseSnapshot.IO(readRate: 0, writeRate: 0.0005)
    #expect(writes.caption(dashboard: false) == "write <1 KB/s")
    #expect(writes.caption(dashboard: true) == "read 0 KB/s · write <1 KB/s")
    let invalid = PulseSnapshot.IO(readRate: .infinity, writeRate: -1)
    #expect(invalid.caption(dashboard: true) == nil)
    let partial = PulseSnapshot.IO(readRate: nil, writeRate: 0.01)
    #expect(partial.caption(dashboard: false) == "write 10 KB/s")
    #expect(partial.caption(dashboard: true) == "write 10 KB/s")
  }
}
