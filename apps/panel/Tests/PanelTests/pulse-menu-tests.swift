import AppKit
import Testing

@testable import Panel

@MainActor
struct PulseMenuTests {
  @Test func fourSlotsStayOrderedAndUnique() throws {
    var options = PulseOptions()
    #expect(options.metrics.isEmpty && !options.animateIcon)
    options.choose(.memory, at: 2)
    options.choose(.processor, at: 0)
    options.choose(.memory, at: 1)
    #expect(options.metrics == [.processor, .memory])
    options.choose(.gpu, at: 1)
    options.choose(.pressure, at: 3)
    options.choose(.swap, at: 4)
    #expect(options.metrics == [.processor, .gpu, .memory, .pressure])
    options.choose(.none, at: 1)
    #expect(options.metric(at: 2) == .memory)
    options.animateIcon = true
    let data = try JSONEncoder().encode(options)
    #expect(try JSONDecoder().decode(PulseOptions.self, from: data) == options)
  }

  @Test func animationRequestsOnlyCPUAndExpensiveMetricsPollLessOften() {
    let animation = PulseMenuSampler(animateIcon: true)
    #expect(PulseMetric.allCases.filter { animation.due($0, at: 0) } == [.processor])
    let selected = PulseMenuSampler(metrics: [.battery, .temperature, .accessory, .disk])
    #expect(selected.interval == 4)
    #expect(!selected.due(.processor, at: 0))
    #expect(selected.due(.temperature, at: 4))
    #expect(!selected.due(.accessory, at: 4))
    #expect(selected.due(.accessory, at: 32))
  }

  @Test func fourReadingsAndSpeedOccupyTwoStableRows() {
    func text(_ sample: PulseMenuSample?, _ speed: NetworkSpeed?) -> NSAttributedString {
      NetworkSpeedDisplay.readings(
        sample, metrics: [.processor, .memory, .gpu, .accessory], speed: speed, withSpeed: true)
    }
    let live = text(
      .init(cpu: 100, memory: 99, gpu: 75, accessory: 32), .init(download: 100_000_000, upload: 20))
    #expect(live.string == "\tCPU 100%\tGPU 75%\t↓ 100 MB/s\n\tRAM 99%\tBT 32%\t↑ 20 B/s")
    #expect(abs(live.size().width - text(nil, nil).size().width) < 1)
    #expect(live.size().height <= 22)
  }

  @Test func oddSlotCountsKeepNetworkSpeedsInTheLastColumn() {
    let sample = PulseMenuSample(pressure: 4, temperature: 65, charging: "On battery")
    let title = NetworkSpeedDisplay.readings(
      sample, metrics: [.pressure, .temperature, .charging], speed: nil, withSpeed: true)
    #expect(title.string == "\tRAM Critical\tOn battery\t↓ —\n\tCPU 65°C\t\t↑ —")
    #expect(title.size().height <= 22)
  }

  @Test func absentReadingsAreNeverShownAsZero() {
    let sample = PulseMenuSample()
    for metric in PulseMetric.allCases where metric != .none {
      #expect(sample.title(metric).contains("—"))
    }
    let speed = NetworkSpeed(download: 500, upload: 100)
    let only = NetworkSpeedDisplay.readings(nil, metrics: [], speed: speed, withSpeed: true)
    #expect(only.string == NetworkSpeedDisplay.title(for: speed).string)
    #expect(
      NetworkSpeedDisplay.readings(nil, metrics: [], speed: nil, withSpeed: false).string.isEmpty)
  }
}
