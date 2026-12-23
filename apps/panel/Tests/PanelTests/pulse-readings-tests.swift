import Foundation
import Testing

@testable import Panel

struct PulseReadingsTests {
  private func sample() throws -> PulseFrame {
    let snapshot = try #require(
      PulseSnapshot.decode(
        #"{"cpu":{"usage":25},"memory":{"swap_used":1024,"swap_total":2048},"disk_io":{"read_rate":5.3,"write_rate":1.2},"thermal":{"battery_power":-3.5,"battery_temp":31}}"#
      ))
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
      let line = #"{"cpu":{"usage":5},"batteries":[{"status":"\#(state)","time_left":"\#(time)"}]}"#
      return PulseSnapshot.decode(line)?.batteries?.first?.timeEstimate
    }
    #expect(label("charging", "2:12") == "2:12 to full")
    #expect(label("discharging", "0:18") == "0:18 left")
    #expect(label("charging", "3:95") == nil)
    #expect(label("charged", "0:00") == nil)
    let sample = PulseMenuSample(watts: 3.1, chargingPower: 0)
    #expect(sample.title(.chargingPower) == "In 0.0 W")
  }

  @Test func invalidWorkloadsAreNotConsideredIdle() {
    #expect(PulseFrame.workload(nil) == nil)
    #expect(PulseFrame.workload(-1) == nil)
    #expect(PulseFrame.workload(0) == "idle")
    #expect(PulseFrame.workload(15) == "light")
    #expect(PulseFrame.workload(40) == "heavy")
    #expect(PulseFrame.workload(100) == "intensive")
  }
}
