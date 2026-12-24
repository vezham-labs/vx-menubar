import Foundation
import Testing

@testable import Panel

struct PulseReadingsTests {
  private func sample() throws -> PulseFrame {
    let snapshot = PulseSnapshot.sample()
    return PulseFrame(
      snapshot: snapshot, gpu: nil, speed: nil, connection: nil, thermalState: "normal",
      processes: [], activity: .init(camera: nil, microphone: nil))
  }

  @Test func peakExpiresAndNeverMixesDifferentSensors() throws {
    var history = PulseHistory()
    var reading = try sample()
    let time = ContinuousClock.now
    reading.sensors.cpuTemperature = 79
    history.append(reading, at: time)
    reading.sensors.cpuTemperature = 68
    history.append(reading, at: time.advanced(by: .seconds(299)))
    #expect(history.peak == 79)
    history.append(reading, at: time.advanced(by: .seconds(300)))
    #expect(history.peak == 68)
    reading.sensors.cpuTemperature = nil
    history.append(reading, at: time.advanced(by: .seconds(301)))
    #expect(history.peak == 31)
    #expect(reading.temperature?.sensor == "battery")
  }

  @Test func reopeningKeepsOnlyUnexpiredThermalSamples() throws {
    var history = PulseHistory()
    var frame = try sample()
    let start = ContinuousClock.now
    frame.sensors.dieTemperature = 79
    history.append(frame, at: start)
    history.endSession()
    #expect(history.memory.isEmpty && history.power.isEmpty)
    frame.sensors.dieTemperature = 63
    history.append(frame, at: start + .seconds(299))
    #expect(history.peak == 79)
    history.endSession()
    history.append(frame, at: start + .seconds(300))
    #expect(history.peak == 63)
  }

  @Test func onlyNumberedDieSensorsQualify() {
    for name in ["PMU tdie1", "PMU tdie10", "PMU2 tdie4"] {
      #expect(PulseThermometer.isDieSensor(name))
    }
    for name in ["PMU tdev1", "PMU tcal", "PMU2 tdie", "PMU tdie5 extra", "gas gauge battery"] {
      #expect(!PulseThermometer.isDieSensor(name))
    }
  }

  @Test func displayedDieAndPeakStayIndependentOfCPUHealth() throws {
    var reading = try sample()
    reading.snapshot = .sample(temperature: 60)
    reading.sensors.cpuTemperature = 60
    let health = try #require(reading.health)
    var history = PulseHistory()
    reading.sensors.dieTemperature = 97
    history.append(reading)
    #expect(reading.temperatureBand == "hot")
    #expect(reading.processorTemperature == 97)
    #expect(reading.health == health)
    reading.sensors.dieTemperature = 86
    history.append(reading)
    #expect(reading.temperatureBand == "warm")
    #expect(history.peak == 97)
    reading.sensors.dieTemperature = .nan
    history.append(reading)
    #expect(reading.processorTemperature == 60)
    #expect(history.peak == 60)
    #expect(reading.temperatureBand == "normal")
  }

  @Test func pressureAndSensorTemperatureAreDistinct() {
    for state in ["normal", "fair", "serious", "critical", "unknown"] {
      var reading = PulseFrame(
        snapshot: .sample(), gpu: nil, speed: nil, connection: nil,
        thermalState: state, processes: [], activity: .init(camera: nil, microphone: nil))
      #expect(reading.processorTemperature == nil)
      #expect(reading.temperatureBand == state)
      reading.sensors.dieTemperature = 69
      #expect(reading.temperatureBand == (state == "fair" ? "normal" : state))
      #expect(reading.thermalState == state)
    }
  }

  @Test func powerUsesBatteryAndTracksDischargeMagnitude() throws {
    var reading = try sample()
    var history = PulseHistory()
    history.append(reading)
    reading.sensors = PulseSensors(batteryVolts: 11, batteryAmps: -0.5, systemWatts: 7)
    history.append(reading)
    #expect(history.power == [3.5, 5.5])
    reading.sensors.batteryAmps = 0
    #expect(reading.batteryWatts == 0)
    #expect(reading.snapshot.memory?.swapUsed == 1024)
    #expect(reading.snapshot.memory?.swapTotal == 2048)
    #expect(reading.snapshot.diskIo?.writeRate == 1.2)
  }

  @Test func timeEstimateRespectsBatteryDirection() throws {
    func label(_ state: String, _ time: String) -> String? {
      PulseSnapshot.Battery.sample(state, time).timeEstimate
    }
    #expect(label("charging", "2:12") == "2:12 to full")
    #expect(label("discharging", "0:18") == "0:18 left")
    #expect(label("charging", "3:95") == nil)
    #expect(label("charged", "0:00") == nil)
    let sample = PulseMenuSample(watts: 3.1, chargingPower: 0)
    #expect(sample.title(.chargingPower) == "In 0.0 W")
  }

  @Test func cpuCaptionTracksOneMinuteDemandPerCore() {
    #expect(PulseFrame.cpuWorkload(load: nil, cores: 8) == nil)
    #expect(PulseFrame.cpuWorkload(load: .infinity, cores: 8) == nil)
    #expect(PulseFrame.cpuWorkload(load: 8, cores: 0) == nil)
    #expect(PulseFrame.cpuWorkload(load: 3.9, cores: 8) == "idle")
    #expect(PulseFrame.cpuWorkload(load: 7.9, cores: 8) == "normal")
    #expect(PulseFrame.cpuWorkload(load: 8.1, cores: 8) == "busy")
    #expect(PulseFrame.cpuWorkload(load: 8.1, cores: 4) == "heavy")
  }

  @Test func invalidWorkloadsAreNotConsideredIdle() {
    #expect(PulseFrame.gpuWorkload(nil) == nil)
    #expect(PulseFrame.gpuWorkload(-1) == nil)
    #expect(PulseFrame.gpuWorkload(0) == "idle")
    #expect(PulseFrame.gpuWorkload(19.99) == "idle")
    #expect(PulseFrame.gpuWorkload(20) == "normal")
    #expect(PulseFrame.gpuWorkload(59.99) == "normal")
    #expect(PulseFrame.gpuWorkload(60) == "busy")
    #expect(PulseFrame.gpuWorkload(80) == "heavy")
    #expect(PulseFrame.gpuWorkload(100) == "heavy")
    #expect(PulseFrame.gpuWorkload(.nan) == nil)
  }
}
