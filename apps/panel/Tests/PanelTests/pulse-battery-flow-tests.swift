import Foundation
import IOKit.ps
import Testing

@testable import Panel

struct PulseBatteryFlowTests {
  @Test func graphSeparatesAdapterInputFromIdlePackAndRating() throws {
    let keys: [String: Any] = [
      kIOPSCurrentCapacityKey: 95.0, kIOPSMaxCapacityKey: 100.0,
      kIOPSPowerSourceStateKey: kIOPSACPowerValue, kIOPSIsChargingKey: false,
    ]
    let plugged = try #require(
      PulseNativeBattery(
        keys: keys, data: nil, cycles: nil, centidegrees: nil,
        telemetry: ["BatteryPower": 0, "SystemPowerIn": 11800]))
    var frame = PulseFrame(
      snapshot: .sample(battery: plugged.info), gpu: nil, speed: nil, connection: nil,
      thermalState: "normal", processes: [], activity: .init(camera: nil, microphone: nil))
    frame.sensors = PulseSensors(
      battery: plugged, batteryVolts: 12, batteryAmps: 0, systemWatts: 9, adapterWatts: 24)
    var history = PulseHistory()
    history.append(frame)
    history.append(frame)
    #expect(plugged.info.stateLabel == "plugged in, not charging")
    #expect(frame.supplyPower?.source == .adapter)
    #expect(history.supply == [11.8, 11.8])
    #expect(history.power == [0, 0])

    frame.sensors.battery = nil
    history.append(frame)
    #expect(frame.supplyPower?.source == .system)
    #expect(history.supply == [9])
    frame.sensors.systemWatts = nil
    history.append(frame)
    #expect(history.supply.isEmpty)
    #expect(frame.supplyPower == nil)

    frame.snapshot = .sample(battery: .sample("discharging"))
    frame.sensors.batteryAmps = -0.5
    history.append(frame)
    #expect(frame.supplyPower?.source == .battery)
    #expect(history.supply == [6])
  }

  @Test func chargingShowsMeasuredInputAndDischargeIgnoresOldAdapterSamples() {
    let charging = PulseSupplyPower(status: "charging", input: 21, pack: 10, system: 11)
    #expect(charging?.watts == 21)
    let portable = PulseSupplyPower(status: "discharging", input: 21, pack: 5, system: 11)
    #expect(portable?.watts == 5)
    #expect(PulseSupplyPower(status: nil, input: 12, pack: 2, system: 10) == nil)
    #expect(PulseSupplyPower(status: "ac", input: .nan, pack: 0, system: .infinity) == nil)
  }

  @Test func controllerAndPackCanReportDifferentPowerLevels() {
    let flow = PulseBatteryFlow(
      telemetry: [
        "BatteryPower": NSNumber(value: UInt64(bitPattern: -9700)),
        "SystemPowerIn": 18000,
        "SystemVoltageIn": 12000,
        "SystemCurrentIn": 2000,
      ], onAC: false)
    #expect(flow.batteryWatts == -9.7)
    #expect(flow.adapterWatts == nil)
  }

  @Test func chargingSeparatesActualInputFromBatteryFlow() {
    let flow = PulseBatteryFlow(
      telemetry: [
        "BatteryPower": 13654,
        "SystemPowerIn": 19967,
        "SystemVoltageIn": 12000,
        "SystemCurrentIn": 2000,
      ], onAC: true)
    #expect(flow.batteryWatts == 13.654)
    #expect(flow.adapterWatts == 19.967)
  }

  @Test func adapterCanPowerTheMacWithoutChargingTheBattery() {
    let flow = PulseBatteryFlow(
      telemetry: [
        "BatteryPower": 0,
        "SystemPowerIn": 0,
        "SystemVoltageIn": 12000,
        "SystemCurrentIn": 2000,
      ], onAC: true)
    #expect(flow.batteryWatts == 0)
    #expect(flow.adapterWatts == 24)
    let supplement = PulseBatteryFlow(telemetry: ["BatteryPower": -2456], onAC: true)
    #expect(supplement.batteryWatts == -2.456)
    #expect(supplement.adapterWatts == nil)
  }

  @Test func cardHelpDistinguishesAdapterInputControllerFlowAndPackPower() throws {
    var frame = PulseFrame(
      snapshot: .sample(), gpu: nil, speed: nil, connection: nil,
      thermalState: "normal", processes: [], activity: .init(camera: nil, microphone: nil))
    frame.sensors = PulseSensors(batteryVolts: 12, batteryAmps: 1, adapterWatts: 24)
    #expect(frame.batteryPowerHelp.contains("Adapter rating 24 W"))
    #expect(!frame.batteryPowerHelp.contains { $0.contains("Adapter input") })
    #expect(frame.batteryPowerHelp.contains("Pack power (voltage × current) 12.0 W"))

    let keys: [String: Any] = [
      kIOPSCurrentCapacityKey: 50.0, kIOPSMaxCapacityKey: 100.0,
      kIOPSPowerSourceStateKey: kIOPSACPowerValue,
    ]
    for (flow, label) in [
      (11000, "Controller flow 11.0 W to battery"),
      (-2000, "Controller flow 2.0 W from battery"),
      (0, "Battery flow 0.0 W"),
    ] {
      frame.sensors.battery = try #require(
        PulseNativeBattery(
          keys: keys, data: nil, cycles: nil, centidegrees: nil,
          telemetry: ["SystemPowerIn": 19500, "BatteryPower": flow]))
      #expect(frame.batteryPowerHelp.contains("Adapter input 19.5 W"))
      #expect(frame.batteryPowerHelp.contains(label))
    }
  }

  @Test func unknownMeasurementsRemainAbsent() {
    for input: [String: Any]? in [
      nil, [:], ["SystemLoad": 5000, "Watts": 24],
      ["BatteryPower": true, "SystemPowerIn": false],
      ["BatteryPower": "1200", "SystemPowerIn": 0, "SystemVoltageIn": 5000],
      ["BatteryPower": 1.5, "SystemPowerIn": -1],
      ["BatteryPower": Int64.min, "SystemPowerIn": 1_000_001],
      [
        "BatteryPower": UInt64(bitPattern: -1_000_001), "SystemVoltageIn": 90000,
        "SystemCurrentIn": 90000,
      ],
    ] {
      let flow = PulseBatteryFlow(telemetry: input, onAC: true)
      #expect(flow.batteryWatts == nil)
      #expect(flow.adapterWatts == nil)
    }
  }

  @Test func conditionIsReportedIndependentlyOfMaximumCapacity() throws {
    let reading = try #require(
      PulseBatteryCapacity.parse(
        Data(
          #"{"SPPowerDataType":[{"sppower_battery_health_info":{"sppower_battery_health":"Check Battery","sppower_battery_health_maximum_capacity":"69%"}}]}"#
            .utf8)))
    #expect(reading.condition == "service recommended")
    #expect(reading.capacity == 69)
    let partial = try #require(
      PulseBatteryCapacity.parse(
        Data(
          #"{"SPPowerDataType":[{"sppower_battery_health_info":{"sppower_battery_health":"Good"}}]}"#
            .utf8)))
    #expect(partial.condition == "normal")
    #expect(partial.capacity == nil)
    #expect(PulseBatteryCapacity.condition("other") == nil)
    #expect(PulseBatteryCapacity.condition(kIOPSFairValue) == "fair")
    #expect(PulseBatteryCapacity.condition(kIOPSPoorValue) == "poor")
  }

  @Test func specificIOPSWarningOverridesOlderReportAndWearAloneCannotTriggerOne() throws {
    let keys: [String: Any] = [
      kIOPSCurrentCapacityKey: 17.0, kIOPSMaxCapacityKey: 100.0,
      kIOPSPowerSourceStateKey: kIOPSACPowerValue,
    ]
    let noReport = try #require(
      PulseNativeBattery(
        keys: keys, data: nil, cycles: 1620, centidegrees: nil, reportedCapacity: 69))
    #expect(noReport.info.health == nil)
    var warning = keys
    warning[kIOPSBatteryHealthConditionKey] = kIOPSPermanentFailureValue
    let current = try #require(
      PulseNativeBattery(
        keys: warning, data: nil, cycles: nil, centidegrees: nil, reportedCondition: "normal",
        telemetry: ["SystemPowerIn": 14500]))
    #expect(current.info.health == "permanent battery failure")
    #expect(current.flow.adapterWatts == 14.5)
  }
}
