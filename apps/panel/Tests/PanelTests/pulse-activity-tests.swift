import Testing

@testable import Panel

@Suite struct PulseActivityTests {
  @Test func missingOrIncompleteReadingsAreUnknown() {
    #expect(PulseActivity.anyInUse([Bool?](), read: { $0 }) == nil)
    #expect(PulseActivity.anyInUse([false, nil], read: { $0 }) == nil)
  }

  @Test func activityWinsEvenWhenAnotherSourceDisappears() {
    #expect(PulseActivity.anyInUse([nil, false, true], read: { $0 }) == true)
  }

  @Test func idleRequiresEverySourceToBeInactive() {
    #expect(PulseActivity.anyInUse([false, false], read: { $0 }) == false)
  }
}
