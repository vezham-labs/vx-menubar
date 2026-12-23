import Foundation
import Testing

@testable import Panel

struct QuickControlsTests {
  @Test func cleanTileShowsAvailableSpaceAndActiveWork() {
    let free: UInt64 = 5_840_000_000
    #expect(CleanModel.Phase.idle.tileStatus(free: free) == "5.8 GB free")
    #expect(CleanModel.Phase.idle.tileStatus(free: 0) == "0 MB free")
    #expect(CleanModel.Phase.idle.tileStatus(free: nil) == "This Mac")
    #expect(CleanModel.Phase.scanning.tileStatus(free: free) == "Scanning")
    #expect(CleanModel.Phase.cleaning.tileStatus(free: free) == "Cleaning")
    #expect(CleanModel.Phase.stopping.tileStatus(free: free) == "Stopping")
    #expect(CleanModel.Phase.reviewed(.nothing).tileStatus(free: free) == "Up to date")
    let review = CleanModel.Phase.reviewed(.init(space: "3 GB", items: nil, empty: false))
    #expect(review.tileStatus(free: free) == "Review")
  }

  @Test func pulseTileUsesOnlyValidScoresAndShortLabels() throws {
    let sample = try #require(
      PulseSnapshot.decode(
        #"{"cpu":{"usage":12},"health_score":74,"health_score_msg":"Good: explanation"}"#))
    #expect(sample.healthLabel == "good")
    #expect(sample.tileStatus == "74 · good")
    #expect(PulseSnapshot.decode(#"{"cpu":{"usage":0},"health_score":0}"#)?.tileStatus == "0/100")
    #expect(PulseSnapshot.decode(#"{"cpu":{"usage":0},"health_score":101}"#)?.tileStatus == nil)
  }
}
