import Foundation
import Testing

@testable import Panel

struct PulsePowerTests {
  @Test func readsOnlyLivePackTemperatureWhenPrimarySensorIsMissing() {
    var requests = 0
    func pack() -> [String: Any] {
      requests += 1
      return ["Temperature": NSNumber(value: 3779)]
    }
    #expect(PulseNativeBattery.centidegrees(direct: 3150, battery: nil, pack: pack()) == 3150)
    #expect(
      PulseNativeBattery.centidegrees(direct: nil, battery: ["Temperature": 3040.0], pack: pack())
        == 3040)
    #expect(requests == 0)
    #expect(PulseNativeBattery.centidegrees(direct: 65535, battery: nil, pack: pack()) == 3779)
    #expect(requests == 1)
    #expect(
      PulseNativeBattery.centidegrees(
        direct: nil, battery: nil,
        pack: ["AverageTemperature": 324.0, "ShutDownTemperature": 3071.0]) == nil)
  }

  @Test func summaryIncludesOnlyReportedBatteryFields() {
    var battery = PulseSnapshot.Battery(
      percent: 95, status: "ac", timeLeft: nil,
      cycleCount: 1, capacity: 69, health: nil)
    #expect(
      battery.overview(limit: 95, adapter: 30) == "69% health · 1 cycle · 95% limit · 30 W adapter")
    battery.capacityIsEstimate = true
    #expect(battery.overview(limit: nil, adapter: nil) == "est. 69% health · 1 cycle")
  }

  @Test func decodesReadOnlyTachometerFormatsWithoutInventingMissingValues() {
    #expect(PulseSMC.decode("ui8 ", bytes: [2]) == 2)
    #expect(PulseSMC.decode("fpe2", bytes: [0x1F, 0x40]) == 2000)
    #expect(PulseSMC.decode("flt ", bytes: [0, 0, 0xfa, 0x44]) == 2000)
    #expect(PulseSMC.decode("flt ", bytes: [0, 0, 0x80, 0x7f]) == nil)
    #expect(PulseSMC.decode("fpe2", bytes: [1]) == nil)
    #expect(PulseSMC.decode("none", bytes: [0]) == nil)
  }

  @Test func powerAndFanAreIndependentAndReadOnlyWhenSelected() {
    let sampler = PulseMenuSampler(metrics: [.systemPower, .fanSpeed])
    #expect(sampler.interval == 4)
    #expect(sampler.due(.systemPower, at: 4))
    #expect(sampler.due(.fanSpeed, at: 4))
    #expect(!sampler.due(.fanSpeed, at: 2))
    #expect(!sampler.due(.watts, at: 8))
    #expect(PulseSensors.systemPower(milliwatts: 9750) == 9.75)
    #expect(PulseSensors.systemPower(milliwatts: -500) == nil)
    let values = PulseMenuSample(watts: 0, systemWatts: 9.75, fanRPM: 2000)
    #expect(values.title(.fanSpeed) == "Fan 2000 RPM")
    #expect(values.title(.systemPower) == "Sys 9.8 W")
    #expect(values.title(.watts) == "Bat 0.0 W")
    #expect(PulseMenuSample(fanRPM: 0).title(.fanSpeed) == "Fan 0 RPM")
    #expect(PulseMenuSample().title(.fanSpeed) == "Fan —")
  }
}
