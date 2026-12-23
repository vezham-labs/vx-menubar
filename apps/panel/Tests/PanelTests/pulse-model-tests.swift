import Foundation
import Synchronization
import Testing

@testable import Panel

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
    #expect(PulseFormat.memory(512 * 1024 * 1024) == "512 MB")
    #expect(PulseFormat.storage(245_107_195_904) == "245 GB")
  }

  @Test func decodesWatchFieldsAndSelectsAvailableSensors() throws {
    let line = #"""
      {
        "hardware":{"cpu_model":"Apple M2","total_ram":"16GB"},
        "health_score":92,
        "cpu":{"usage":12.5,"e_core_count":4,"per_core":[5,20],"per_core_estimated":true},
        "gpu":[{"usage":-1},{"usage":0,"core_count":10}],
        "memory":{"total":17179869184,"used_percent":62.5},
        "disks":[{"mount":"/Volumes/USB","total":100,"used":40},{"mount":"/","total":80,"used":25}],
        "disk_io":{"read_rate":1.25},
        "thermal":{"cpu_temp":0,"gpu_temp":-1,"battery_temp":34.5},
        "batteries":[{"cycle_count":12}],
        "unrelated":true
      }
      """#
    let snapshot = try #require(PulseSnapshot.decode(line))
    #expect(snapshot.hardware?.cpuModel == "Apple M2")
    #expect(snapshot.score == 92)
    #expect(snapshot.tileStatus == "92/100")
    #expect(snapshot.healthExplanation == "Mole CLI")
    #expect(snapshot.cpu?.eCoreCount == 4)
    #expect(snapshot.cpu?.perCore == [5, 20])
    #expect(snapshot.cpu?.perCoreEstimated == true)
    #expect(snapshot.graphics?.coreCount == 10)
    #expect(snapshot.memory?.usedPercent == 62.5)
    #expect(snapshot.startupDisk?.free == 55)
    #expect(snapshot.diskIo?.readRate == 1.25)
    #expect(snapshot.temperature?.sensor == "battery")
    #expect(snapshot.temperature?.degrees == 34.5)
    #expect(snapshot.batteries?.first?.cycleCount == 12)
  }

  @Test func ignoresNoiseAndKeepsUsefulPartialReadings() throws {
    for line in ["not JSON", "{}", #"{"health_score":76}"#, #"{"memory":{"total":0}}"#] {
      #expect(PulseSnapshot.decode(line) == nil)
    }
    #expect(PulseSnapshot.decode(#"{"cpu":{"usage":0}}"#)?.cpu?.usage == 0)
    let disk = try #require(
      PulseSnapshot.decode(
        #"{"health_score":101,"disks":[{"mount":"/","total":20,"used":22}]}"#))
    #expect(disk.startupDisk?.free == 0)
    #expect(disk.score == nil && disk.temperature == nil)
  }

  @Test func historyBoundsSeriesAndResetsOnlyMissingValues() throws {
    let sample = try #require(PulseSnapshot.decode(#"{"memory":{"total":100,"used_percent":42}}"#))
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

  @Test func ranksThreeProcessesWithStableTiesAndUnknownCPU() throws {
    let sample = try #require(PulseSnapshot.decode(#"{"cpu":{"usage":1}}"#))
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

  @Test func missingCLIStartsNoWorker() {
    let model = PulseModel(
      locate: { nil },
      run: { _, _, _ in
        Issue.record("Unexpected watch")
        return 1
      },
      read: { _ in nil })
    model.start()
    #expect(model.error?.contains("Mole") == true)
    #expect(model.job == nil && model.frame == nil)
    #expect(model.isPresented)
    model.stop()
    #expect(!model.isPresented)
  }

  @Test func scoreLabelAndExplanationStayWithTheSameCLISample() throws {
    let line =
      #"{"cpu":{"usage":25},"health_score":72,"health_score_msg":"Good: Disk Almost Full, High CPU"}"#
    let snapshot = try #require(PulseSnapshot.decode(line))
    #expect(snapshot.tileStatus == "72 · good")
    #expect(snapshot.healthExplanation == "Mole CLI · good · disk almost full, high CPU")
    let invalid = try #require(
      PulseSnapshot.decode(
        #"{"cpu":{"usage":1},"health_score":101,"health_score_msg":"Excellent"}"#))
    #expect(
      invalid.healthLabel.isEmpty && invalid.tileStatus == nil && invalid.healthExplanation == nil)
  }

  @Test func scoreFollowsTheStreamAndClearsWhenTheWatchFails() async throws {
    let binary = try #require(MoleInstallation(URL(fileURLWithPath: "/usr/bin/true")))
    let (lines, input) = AsyncStream<String>.makeStream()
    let model = PulseModel(
      locate: { binary },
      run: { _, _, emit in
        for await line in lines { emit(line) }
        return 1
      },
      read: { line in
        guard let sample = PulseSnapshot.decode(line) else { return nil }
        return await Self.frame(sample)
      })
    model.start()
    defer {
      input.finish()
      model.stop()
    }
    let job = try #require(model.job)
    for (value, label) in [(60, "Fair"), (72, "Good"), (0, "Needs Attention")] {
      input.yield(#"{"cpu":{"usage":1},"health_score":\#(value),"health_score_msg":"\#(label)"}"#)
      let deadline = ContinuousClock.now + .seconds(2)
      while model.frame?.snapshot.score != value && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(5))
      }
      #expect(model.frame?.snapshot.score == value)
      #expect(model.recentHealth() == "\(value) · \(label.lowercased())")
    }
    input.finish()
    await job.value
    #expect(model.error != nil && model.recentHealth() == nil)
  }

  @Test func stoppingCancelsOneWatchAndClearsReadings() async throws {
    let binary = try #require(MoleInstallation(URL(fileURLWithPath: "/usr/bin/true")))
    let sample = try #require(
      PulseSnapshot.decode(
        #"{"cpu":{"usage":15},"health_score":72,"health_score_msg":"Good: details"}"#))
    let frame = Self.frame(sample, gpu: 20)
    let calls = Mutex<[MoleProcess.Operation]>([])
    let model = PulseModel(
      locate: { binary },
      run: { _, operation, emit in
        calls.withLock { $0.append(operation) }
        emit("ignore")
        emit("sample")
        try await Task.sleep(for: .seconds(4))
        Issue.record("Watch survived stop")
        return 1
      },
      read: { $0 == "sample" ? frame : nil })
    model.start()
    model.start()
    let job = try #require(model.job)
    let deadline = ContinuousClock.now + .seconds(2)
    while model.frame == nil && ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(model.frame?.snapshot.cpu?.usage == 15)
    #expect(model.history.gpu == [20])
    model.stop()
    #expect(model.draining != nil && !model.isPresented)
    #expect(model.recentHealth() == "72 · good")
    #expect(model.recentHealth(at: .now + .seconds(61)) == nil)
    await job.value
    #expect(calls.withLock { $0 } == [.status])
    #expect(job.isCancelled && model.job == nil)
    #expect(model.frame == nil && model.history.gpu.isEmpty && model.error == nil)
  }
}
