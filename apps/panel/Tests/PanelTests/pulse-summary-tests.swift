import Testing

@testable import Panel

struct PulseSummaryTests {
  @Test func presentsLeadingReasonWithoutModifyingDeductions() throws {
    var sample = PulseSnapshot.sample(cpu: 88, pressure: "warn", usedGB: 241)
    let score = try #require(PulseHealth(sample))
    #expect(score.score == 50)
    #expect(sample.headline(score, sustainedCPU: false) == "4.0 GB free on the startup disk")
    #expect(sample.headline(score, sustainedCPU: true) == "High CPU use · check Top Processes")
    sample.driveHealth = .failing
    #expect(sample.headline(score, sustainedCPU: true) == "Drive failure risk · back up this Mac")
    #expect(PulseHealth(sample) == score)
  }

  @Test func ignoresMissingOrHealthySamplesAndSelectsTheLargestDeduction() {
    for sample in [PulseSnapshot.sample(), .sample(cpu: nil)] {
      #expect(sample.headline(PulseHealth(sample), sustainedCPU: false) == nil)
    }
    let hot = PulseSnapshot.sample(cpu: 60, temperature: 97)
    #expect(hot.headline(PulseHealth(hot), sustainedCPU: false) == "High CPU temperature")
    let critical = PulseSnapshot.sample(pressure: "critical")
    #expect(
      critical.headline(PulseHealth(critical), sustainedCPU: false) == "Critical memory pressure")
  }
}
