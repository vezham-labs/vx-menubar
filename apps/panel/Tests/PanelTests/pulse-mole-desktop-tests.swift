import Foundation
import Testing

@testable import Panel

struct PulseMoleDesktopTests {
  private let date = Date(timeIntervalSinceReferenceDate: 1234)

  private func fixture(_ text: String, test: (URL) throws -> Void) throws {
    let path = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try Data(text.utf8).write(to: path, options: .withoutOverwriting)
    defer { try? FileManager.default.removeItem(at: path) }
    try test(path)
  }

  @Test func scoreIsFromMoleAndExpiresEvenWhenTheFileIsStillPresent() throws {
    let sample = #"""
      {"savedAt":1234,"snapshot":{
        "healthScore":50,
        "healthFactors":[{"label":"Disk space low","penalty":20}],
        "unknown":"ignored"
      }}
      """#
    try fixture(sample) { url in
      let result = try #require(PulseMoleDesktop.readHealth(url: url, now: date + 64))
      #expect(result.score == 50)
      #expect(result.label == "Fair")
      #expect(result.explanation.contains("Mole Desktop"))
      #expect(result.explanation.contains("Disk space low −20"))
      #expect(!result.explanation.contains("ignored"))
      #expect(PulseMoleDesktop.readHealth(url: url, now: date + 76) == nil)
      #expect(PulseMoleDesktop.readHealth(url: url, now: date - 1) == nil)
      let link = url.appendingPathExtension("link")
      try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
      defer { try? FileManager.default.removeItem(at: link) }
      #expect(PulseMoleDesktop.readHealth(url: link, now: date) == nil)
    }
  }

  @Test func rejectsPartialOversizedAndInvalidSnapshots() throws {
    for sample in [
      #"{"savedAt":1234,"snapshot":{"healthScore":60}}"# + String(repeating: " ", count: 65_536),
      #"{"savedAt":1234,"snapshot":{"healthScore":101}}"#,
      #"{"savedAt":1234,"snapshot":{"healthScore":-1}}"#,
      #"{"savedAt":1234,"snapshot":{"healthScore":60,"healthFactors":[{"label":"A","penalty":0}]}}"#,
      #"{"savedAt":1234,"snapshot":{"healthScore":6"#,
    ] {
      try fixture(sample) { url in
        #expect(PulseMoleDesktop.readHealth(url: url, now: date) == nil)
      }
    }
  }

  @Test func desktopCountersAreIndependentAndRequireWholeNonnegativeValues() throws {
    let appsKey = "operationsLog.stats.appsUninstalled"
    var sample: [String: NSNumber] = [
      "operationsLog.stats.bytesCleaned": 7_404_269_568, appsKey: 5,
      "operationsLog.stats.optimizationsRun": 24,
      "operationsLog.stats.bytesUninstalled": 123,
    ]
    let totals = try #require(PulseMoleDesktop.Totals(counters: sample))
    #expect(totals.cleaned == 7_404_269_568)
    #expect(totals.apps == 5)
    #expect(totals.optimizations == 24)
    sample[appsKey] = nil
    #expect(PulseMoleDesktop.Totals(counters: sample) == nil)
    for invalid: NSNumber in [-1, 1.5, true, NSNumber(value: UInt64.max)] {
      sample[appsKey] = invalid
      #expect(PulseMoleDesktop.Totals(counters: sample) == nil)
    }
    sample[appsKey] = 0
    #expect(PulseMoleDesktop.Totals(counters: sample)?.apps == 0)
  }
}
