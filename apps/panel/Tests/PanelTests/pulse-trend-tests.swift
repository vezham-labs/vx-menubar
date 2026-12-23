import SwiftUI
import Testing

@testable import Panel

@MainActor
struct PulseTrendTests {
  private func points(_ heights: [CGFloat]) -> [CGPoint] {
    heights.enumerated().map { CGPoint(x: CGFloat($0.offset) * 5, y: $0.element) }
  }

  @Test func separatedLinesCrossingsAndSingleTouchesStaySolid() {
    let download = points([7, 7, 7])
    for heights: [CGFloat] in [[12, 13, 12], [2, 12, 2], [3, 7, 4], [2, 7, 14]] {
      let upload = points(heights)
      let result = PulseTrend.paths(upload, over: download)
      #expect(result.shared.isEmpty)
      #expect(result.solid == Path { $0.addLines(upload) })
    }
  }

  @Test func onlySharedRunsUseDashes() {
    let download = points([5, 5, 5, 5, 5, 5, 5, 5])
    let upload = points([13, 5, 5, 5, 12, 5, 5, 11])
    let result = PulseTrend.paths(upload, over: download)
    let shared = Path { path in
      path.addLines(Array(upload[1...3]))
      path.addLines(Array(upload[5...6]))
    }
    let solid = Path { path in
      path.addLines(Array(upload[0...1]))
      path.addLines(Array(upload[3...5]))
      path.addLines(Array(upload[6...7]))
    }
    #expect(result.shared == shared)
    #expect(result.solid == solid)
  }

  @Test func visuallyCoincidentReadingsShareOneContinuousPath() {
    let download = points([0, 1, 8, 2, 0])
    let upload = points([0, 1.5, 8, 2.25, 0])
    for values in [download, upload] {
      let result = PulseTrend.paths(values, over: download)
      #expect(result.solid.isEmpty)
      #expect(result.shared == Path { $0.addLines(values) })
    }
  }

  @Test func shortOrUnpairedSamplesNeverCreateSharedSegments() {
    let values = points([0, 0, 0])
    for other in [[], points([0]), points([0, 0])] {
      let result = PulseTrend.paths(values, over: other)
      #expect(result.solid == Path { $0.addLines(values) })
      #expect(result.shared.isEmpty)
      #expect(PulseTrend.paths(other, over: values).shared.isEmpty)
    }
  }
}
