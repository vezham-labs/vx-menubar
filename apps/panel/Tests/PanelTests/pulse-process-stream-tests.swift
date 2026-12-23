import Foundation
import Testing

@testable import Panel

struct PulseProcessStreamTests {
  private let header = "PID    UID   MEM    %CPU   POWER\n"
  private let first = "431    88    844M   3.2    3.4\n"
  private let second = "452    0     48K    0.0    0.0\n"

  private func summary(_ count: Int) -> String {
    "Processes: \(count) total, 1 running, \(count - 1) sleeping, 3022 threads\n"
  }

  @Test func waitsForEveryRowAndTheLastNewline() {
    var frames = PulseProcessStream.Frames()
    let report = Data((summary(2) + header + first + second).utf8)
    let partial = frames.append(report.dropLast())
    #expect(partial.isEmpty)
    let complete = frames.append(Data("\n".utf8))
    #expect(complete == [report])
    let extra = frames.append(Data(("\n" + first).utf8))
    #expect(extra.isEmpty)
  }

  @Test func deliversCompleteReportsInOrderAcrossArbitraryReadBoundaries() {
    let one = Data((summary(1) + header + first).utf8)
    let two = Data((summary(2) + header + second + first).utf8)
    let input = one + two + one
    for size in [1, 2, 7, 31, one.count + 4, input.count] {
      var frames = PulseProcessStream.Frames()
      var output = [Data]()
      for start in stride(from: 0, to: input.count, by: size) {
        output += frames.append(input[start..<min(start + size, input.count)])
      }
      #expect(output == [one, two, one])
    }
  }

  @Test func countsOnlyNonblankRowsFollowingTheHeader() throws {
    var frames = PulseProcessStream.Frames()
    let preamble = "CPU usage: 12.0% user, 8.0% sys, 80.0% idle\n\n"
    let prefix = summary(2) + preamble + header + "\n" + first + " \t \n"
    let partial = frames.append(Data(prefix.utf8))
    #expect(partial.isEmpty)
    let output = frames.append(Data(second.utf8))
    #expect(output.count == 1)
    let text = String(decoding: try #require(output.first), as: UTF8.self)
    #expect(text.hasPrefix(summary(2)))
    #expect(text.contains(header))
    #expect(text.contains(first))
    #expect(text.hasSuffix(second))
  }

  @Test func nextSummaryReplacesATruncatedReport() {
    var frames = PulseProcessStream.Frames()
    let unfinished = summary(2) + header + first
    let valid = Data((summary(1) + header + second).utf8)
    let output = frames.append(Data(unfinished.utf8) + valid)
    #expect(output == [valid])
  }

  @Test func rejectsInvalidCountsAndMissingOrWrongHeadersThenResynchronizes() {
    let valid = Data((summary(1) + header + second).utf8)
    let invalid = [
      "Processes: 0 total, 0 running, 0 sleeping, 0 threads\n" + header,
      "Processes: -1 total, 1 running\n" + header,
      "Processes: one total, 1 running\n" + header,
      "Processes: 1.5 total, 1 running\n" + header,
      "Processes: 999999999999999999999999 total, 1 running\n" + header,
      header,
      summary(1),
      summary(1) + "PID UID MEM\n",
      summary(1) + "PID UID MEM %CPU\n",
      summary(1) + "PID UID %CPU MEM\n",
    ]
    for prefix in invalid {
      var frames = PulseProcessStream.Frames()
      let output = frames.append(Data((prefix + first).utf8) + valid)
      #expect(output == [valid])
    }
  }

  @Test func capsLargeProcessCountsAtTheRequestedTopRowLimit() {
    var frames = PulseProcessStream.Frames()
    let prefix = summary(5000) + header + String(repeating: first, count: 4095)
    let partial = frames.append(Data(prefix.utf8))
    #expect(partial.isEmpty)
    let complete = frames.append(Data(second.utf8))
    #expect(complete == [Data((prefix + second).utf8)])
  }

  @Test func oversizedUnterminatedInputCannotCompleteAnOldReport() {
    var frames = PulseProcessStream.Frames()
    let start = frames.append(Data((summary(2) + header + first).utf8))
    #expect(start.isEmpty)
    let overflow = frames.append(Data(repeating: UInt8(ascii: "x"), count: 262_145))
    #expect(overflow.isEmpty)
    let valid = Data((summary(1) + header + second).utf8)
    let output = frames.append(Data("\n".utf8) + valid)
    #expect(output == [valid])
  }
}
