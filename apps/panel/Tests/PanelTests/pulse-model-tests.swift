import Foundation
import Synchronization
import Testing

@testable import Panel

extension PulseSnapshot {
  static func sample(
    cpu: Double? = 20, pressure: String? = "normal", usedGB: UInt64 = 100,
    battery: Battery? = nil, temperature: Double? = nil
  ) -> Self {
    PulseSnapshot(
      uptime: nil, hardware: nil,
      cpu: CPU(
        usage: cpu, perCore: nil, perCoreEstimated: nil, coreCount: 8,
        eCoreCount: 4, load1: nil),
      gpu: nil,
      memory: Memory(
        total: 8192, used: 4096, usedPercent: 50, pressure: pressure,
        swapUsed: 1024, swapTotal: 2048),
      disks: [Disk(mount: "/", total: 245_000_000_000, used: usedGB * 1_000_000_000)],
      diskIo: IO(readRate: 5.3, writeRate: 1.2),
      thermal: Thermal(cpuTemp: temperature, gpuTemp: nil, batteryTemp: 31, batteryPower: -3.5),
      batteries: battery.map { [$0] })
  }
}

extension PulseSnapshot.Battery {
  static func sample(
    _ status: String, _ time: String? = nil, charge: Int = 80,
    cycles: Int? = nil, capacity: Int? = nil
  ) -> Self {
    .init(
      percent: Double(charge), status: status, timeLeft: time,
      cycleCount: cycles, capacity: capacity, health: nil)
  }
}

@MainActor
struct PulseModelTests {
  private static func frame(
    _ snapshot: PulseSnapshot, gpu: Double? = nil, speed: NetworkSpeed? = nil,
    processes: [PulseProcess] = []
  ) -> PulseFrame {
    PulseFrame(
      snapshot: snapshot, gpu: gpu, speed: speed, connection: nil, thermalState: "normal",
      processes: processes, activity: .init(camera: nil, microphone: nil))
  }

  @Test func memoryAndDiskUseTheirRespectiveUnits() {
    #expect(PulseFormat.memory(8_589_934_592) == "8.0 GB")
    #expect(PulseFormat.memory(6_678_674_145) == "6.22 GB")
    #expect(PulseFormat.memory(5_905_580_032) == "5.5 GB")
    #expect(PulseFormat.memory(512 * 1024 * 1024) == "512 MB")
    #expect(PulseFormat.storage(245_107_195_904) == "245 GB")
  }

  @Test func historyBoundsSeriesAndResetsOnlyMissingValues() {
    let sample = PulseSnapshot.sample()
    var history = PulseHistory()
    for value in 0...PulseHistory.limit {
      let rate = Double(value)
      history.append(Self.frame(sample, gpu: rate, speed: .init(download: rate, upload: rate + 1)))
    }
    let expected = (1...PulseHistory.limit).map(Double.init)
    #expect(history.memory.count == PulseHistory.limit)
    #expect(history.gpu == expected)
    #expect(history.download == expected)
    #expect(history.upload == expected.map { $0 + 1 })
    history.append(Self.frame(sample, gpu: -1))
    #expect(history.gpu.isEmpty && history.download.isEmpty && history.upload.isEmpty)
    #expect(history.memory.count == PulseHistory.limit)
    history.append(Self.frame(sample, gpu: 0))
    #expect(history.gpu == [0])
  }

  @Test func ranksThreeProcessesWithStableTiesAndUnknownCPU() {
    let sample = PulseSnapshot.sample()
    let frame = Self.frame(
      sample,
      processes: [
        .init(id: 4, name: "New", bytes: 90, cpu: nil),
        .init(id: 3, name: "Third", bytes: 40, cpu: 0),
        .init(id: 2, name: "Second", bytes: 50, cpu: 0),
        .init(id: 1, name: "First", bytes: 50, cpu: 0),
        .init(id: 5, name: "Busy", bytes: 20, cpu: 10),
      ])
    #expect(frame.topProcesses(byCPU: true).map(\.id) == [5, 1, 2])
    #expect(frame.topProcesses(byCPU: false).map(\.id) == [4, 1, 2])
  }

  @Test func scoreMatchesTheFactorsOnTheAir() throws {
    let battery = PulseSnapshot.Battery.sample("ac", cycles: 1619, capacity: 69)
    let sample = PulseSnapshot.sample(pressure: "warn", usedGB: 237, battery: battery)
    let result = try #require(PulseHealth(sample))
    #expect(result.summary == "50 · fair")
    #expect(
      result.explanation
        == "low disk space −20 · memory pressure −10 · battery cycles −10 · battery capacity −10")
    #expect(result.score == 100 - result.factors.reduce(0) { $0 + $1.points })
    #expect(PulseHealth(.sample(usedGB: 237, battery: battery))?.score == 60)
    #expect(PulseHealth(.sample(usedGB: 237))?.score == 80)
  }

  @Test func avoidsPenalizingMissingOptionalHardwareAndRejectsInvalidInputs() {
    #expect(PulseHealth(.sample())?.summary == "100 · excellent")
    #expect(PulseHealth(.sample(battery: .sample("ac", capacity: 0)))?.score == 100)
    #expect(PulseHealth(.sample(cpu: nil)) == nil)
    for invalid in [-0.01, 100.01, 101, Double.infinity, .nan] {
      #expect(PulseHealth(.sample(cpu: invalid)) == nil)
    }
    #expect(PulseHealth(.sample(pressure: nil)) == nil)
    #expect(PulseHealth(.sample(usedGB: 246)) == nil)
    #expect(PulseHealth(.sample(usedGB: 200))?.score == 90)
    #expect(PulseHealth(.sample(pressure: "critical", temperature: 90))?.score == 70)
  }

  @Test func scoreRespondsToLoadWithoutLosingTheOtherDeductions() {
    let battery = PulseSnapshot.Battery.sample("ac", cycles: 1000, capacity: 79)
    let burst: [(Double, Int, Int)] = [
      (49.99, 50, 50), (50, 50, 50), (50.01, 50, 40), (50.4, 50, 40), (50.6, 51, 40),
      (70, 70, 40), (71, 71, 40), (79, 79, 40), (84.4, 84, 40), (84.6, 85, 40),
      (84.99, 85, 40), (85, 85, 30), (85.01, 85, 30), (91, 91, 30), (85, 85, 30),
      (84, 84, 40), (51, 51, 40), (50, 50, 50), (20, 20, 50),
    ]
    for (load, displayed, score) in burst {
      let frame = PulseSnapshot.sample(
        cpu: load, pressure: "warn", usedGB: 237, battery: battery)
      #expect(frame.cpu?.displayedUsage == displayed)
      let result = PulseHealth(frame)
      #expect(result?.score == score)
      let penalty = result?.factors.first { $0.name == "CPU load" }?.points ?? 0
      #expect(penalty == 50 - score)
    }
    #expect(
      PulseHealth(
        .sample(cpu: 97, pressure: "critical", usedGB: 241, battery: battery, temperature: 96))?
        .summary == "0 · needs attention")
  }

  @Test func sessionHintsIgnoreUnrelatedWorkAndHandleEqualCountReplacement() {
    var watch = PulseSessionWatch()
    var checks = [Int32]()
    func verify(_ pid: Int32) -> Int32? {
      checks.append(pid)
      return pid == 30 ? pid : nil
    }
    func changed(_ ids: Set<Int32>) -> Bool {
      watch.observe(ids, loginID: verify)
    }
    #expect(!changed([10, 20]))
    #expect(!changed([20, 10]))
    #expect(checks.isEmpty)
    #expect(!changed([10, 21]))
    #expect(checks == [21])
    #expect(changed([10, 30]))
    #expect(!changed([10, 30]))
    watch.track(logins: [30])
    #expect(changed([10]))
    #expect(!changed([10]))
    #expect(checks == [21, 30])
  }

  @Test func firstAllocationIsRecheckedOnceEvenIfTheShellKeepsItsPID() {
    var watch = PulseSessionWatch()
    watch.track(logins: [10])
    func probe(_ ids: Set<Int32>) -> Bool {
      watch.observe(ids) { $0 == 20 ? 20 : nil }
    }
    #expect(!probe([10]))
    #expect(probe([10, 20]))
    watch.track(logins: [10, 20])
    #expect(probe([10, 20]))
    watch.track(logins: [10, 20])
    #expect(!probe([10, 20]))
    #expect(!probe([10, 20, 31]))
    #expect(probe([10]))
    watch.track(logins: [10])
    #expect(!probe([10]))
  }

  @Test func commandsInAnExistingSessionDoNotRequestExtraSamples() {
    var watch = PulseSessionWatch()
    watch.track(logins: [30])
    let initial = watch.observe([30, 31]) { _ in nil }
    #expect(!initial)
    for command: Int32 in [40, 41, 42] {
      let changed = watch.observe([30, 31, command]) { _ in 30 }
      #expect(!changed)
    }
    // The next shell belongs to a different, previously unmeasured login.
    let newSession = watch.observe([30, 31, 43]) { _ in 32 }
    #expect(newSession)
  }

  @Test func sessionChangePublishesBetweenFramesWithoutAdvancingHistory() async throws {
    let sample = Self.frame(.sample())
    let model = PulseModel { sample }
    model.start()
    defer { model.stop() }
    let until = ContinuousClock.now + .seconds(3)
    while model.frame == nil && ContinuousClock.now < until {
      try await Task.sleep(for: .milliseconds(5))
    }
    let first = try #require(model.frame)
    let history = model.history.memory
    let cpu = try #require(first.snapshot.cpu)
    let row = PulseProcess(id: 51, name: "Terminal", bytes: 1024, cpu: nil)
    model.refreshCPU(cpu, sessions: [row])
    #expect(model.frame?.processes == [row])
    #expect(model.frame?.health == first.health)
    #expect(model.history.memory == history)
    model.refreshCPU(cpu)
    #expect(model.frame?.processes == [row])
    model.refreshCPU(cpu, sessions: [])
    #expect(model.frame?.processes.isEmpty == true)
    #expect(model.history.memory == history)
  }

  @Test func cadenceResistsDriftAndSkipsMissedTicks() {
    var cadence = PulseCadence()
    let start = ContinuousClock.now
    func advance(_ began: Int, _ ended: Int) -> Duration {
      cadence.next(started: start + .milliseconds(began), finished: start + .milliseconds(ended))
        - start
    }
    let warmup = advance(0, 120)
    #expect(warmup == .milliseconds(350))
    #expect(cadence.cpuProbes(after: start, before: start + warmup).isEmpty)
    let ticks = cadence.cpuProbes(
      after: start + warmup, before: start + warmup + .milliseconds(1200))
    #expect(
      ticks.map { $0 - start } == [.milliseconds(650), .milliseconds(950), .milliseconds(1250)])
    #expect(advance(371, 460) == .milliseconds(1550))
    #expect(advance(1570, 1720) == .milliseconds(2750))
    #expect(advance(2750, 4110) == .milliseconds(4160))
    #expect(advance(9000, 9200) == .seconds(10))
  }

  @Test func singleSamplerStopsAndKeepsOnlyTheShortLabel() async throws {
    let frame = Self.frame(.sample(usedGB: 237))
    let calls = Mutex(0)
    let model = PulseModel {
      calls.withLock { $0 += 1 }
      return frame
    }
    model.start()
    model.start()
    let job = try #require(model.job)
    let deadline = ContinuousClock.now + .seconds(3)
    while model.frame == nil && ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(model.isPresented)
    #expect(model.frame?.health?.score == 80 && calls.withLock { $0 } == 1)
    let initialHistory = model.history.memory
    model.refreshCPU(try #require(PulseSnapshot.sample(cpu: 92).cpu))
    #expect(model.frame?.snapshot.cpu?.displayedUsage == 92)
    #expect(model.frame?.health?.score == 60)
    #expect(model.frame?.health?.explanation == "low disk space −20 · CPU load −20")
    #expect(model.recentHealth() == "60 · fair")
    model.refreshCPU(try #require(PulseSnapshot.sample(cpu: 90).cpu))
    #expect(model.frame?.snapshot.cpu?.displayedUsage == 92)
    model.refreshCPU(try #require(PulseSnapshot.sample(cpu: 20).cpu))
    #expect(model.frame?.health?.score == 80)
    #expect(model.history.memory == initialHistory)
    model.stop()
    await job.value
    model.refreshCPU(try #require(PulseSnapshot.sample(cpu: 92).cpu))
    #expect(model.job == nil && !model.isPresented && model.frame == nil)
    #expect(model.history.memory.isEmpty)
    #expect(model.recentHealth() == "80 · good")
    #expect(model.recentHealth(at: .now + .seconds(61)) == nil)
  }

  @Test func menuAndDashboardShareOneSamplerUntilBothClose() async throws {
    let frame = Self.frame(.sample())
    let model = PulseModel { frame }
    model.start(.menu)
    let first = try #require(model.job)
    model.start(.dashboard)
    model.start(.dashboard)
    model.stop(.menu)
    model.stop(.menu)
    #expect(!model.isPresented && model.job == first && !first.isCancelled)
    model.start(.menu)
    model.stop(.dashboard)
    #expect(model.isPresented && model.job == first)
    model.stop(.menu)
    #expect(first.isCancelled && model.job == nil)
    await first.value
    model.start(.dashboard)
    let next = try #require(model.job)
    #expect(!model.isPresented && next != first)
    model.start(.menu)
    model.shutdown()
    await next.value
    #expect(!model.isPresented && next.isCancelled && model.frame == nil)
  }

  @Test func lateSampleCannotRepopulateClosedMenu() async throws {
    let frame = Self.frame(.sample())
    let model = PulseModel { frame }
    model.start()
    let job = try #require(model.job)
    model.stop()
    await job.value
    #expect(model.frame == nil && model.recentHealth() == nil)
  }
}
