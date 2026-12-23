import Foundation
import Testing

@testable import Panel

struct PulseTileHelpTests {
  private func frame(_ rows: [PulseProcess] = []) -> PulseFrame {
    PulseFrame(
      snapshot: .sample(), gpu: nil, speed: nil, connection: nil,
      thermalState: "normal", processes: rows, activity: .init(camera: nil, microphone: nil))
  }

  @Test func diskActivityKeepsSmallTransfersDistinctFromIdle() {
    #expect(PulseFormat.transfer(nil) == nil)
    #expect(PulseFormat.transfer(.nan) == nil)
    #expect(PulseFormat.transfer(-1) == nil)
    #expect(PulseFormat.transfer(0) == "0 KB/s")
    #expect(PulseFormat.transfer(0.0007) == "<1 KB/s")
    #expect(PulseFormat.transfer(0.06) == "60 KB/s")
    #expect(PulseFormat.transfer(7.5) == "7.5 MB/s")
    #expect(PulseFormat.transfer(1230) == "1.23 GB/s")
  }

  @Test func tooltipsUseTheSameFrameAndOmitUnavailableSensors() {
    var sample = frame()
    #expect(sample.gpuHelp == "GPU usage")
    #expect(sample.memoryHelp.contains("Swap used"))
    #expect(sample.storageHelp.contains("Read 5.3 MB/s"))
    sample.sensors.efficiencyGHz = 1.5
    sample.sensors.gpuGHz = 0.53
    #expect(sample.cpuHelp.contains("1.50 GHz"))
    #expect(!sample.cpuHelp.contains("Performance cores 0"))
    #expect(sample.gpuHelp.contains("0.53 GHz"))
  }

  @Test func sustainedIssuesAreDeduplicatedAndDoNotChangeHealth() {
    let row = PulseProcess(
      id: 100, name: "Renderer", bytes: 10, cpu: 150,
      power: 42, start: 15, cpuDuration: .seconds(310), drainDuration: .seconds(33))
    let sample = frame([row])
    let notes = sample.activityAdvisories(cpuHigh: true)
    #expect(notes.count == 2)
    #expect(notes.first == PulseCPUAdvisory.message)
    #expect(notes.last?.contains("Renderer") == true)
    #expect(sample.health == frame().health)
    #expect(frame().activityAdvisories(cpuHigh: false).isEmpty)
  }
}
