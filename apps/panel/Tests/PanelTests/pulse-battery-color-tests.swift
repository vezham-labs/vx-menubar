import SwiftUI
import Testing

@testable import Panel

@MainActor
struct PulseBatteryColorTests {
  @Test func lowChargeIsRedEvenIfLowPowerModeIsOff() {
    for percent: Double in [0, 10, 15, 20, 20.4] {
      #expect(PulseBattery.fill(level: percent, charging: false, lowPower: false) == .red)
      #expect(PulseBattery.fill(level: percent, charging: false, lowPower: true) == .red)
    }
    #expect(PulseBattery.fill(level: 21, charging: false, lowPower: false) == .green)
    #expect(PulseBattery.fill(level: 21, charging: false, lowPower: true) == .yellow)
  }

  @Test func aChargingBatteryIsGreenAtAnyLevel() {
    for percent: Double in [5, 15, 20, 75, 100] {
      #expect(PulseBattery.fill(level: percent, charging: true, lowPower: false) == .green)
      #expect(PulseBattery.fill(level: percent, charging: true, lowPower: true) == .green)
    }
  }
}
