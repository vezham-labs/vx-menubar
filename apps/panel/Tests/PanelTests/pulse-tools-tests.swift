import Foundation
import IOKit.pwr_mgt
import Testing

@testable import Panel

@MainActor
struct PulseToolsTests {
  @Test func togglesHoldAndReleaseOnlyTheirOwnAssertions() {
    var types = [String]()
    var released = [IOPMAssertionID]()
    let tools = PulseTools(
      create: { type, _ in
        types.append(type as String)
        return IOPMAssertionID(types.count)
      },
      release: {
        released.append($0)
        return kIOReturnSuccess
      })
    #expect(!tools.awake && !tools.screen && types.isEmpty)
    tools.toggleAwake()
    #expect(tools.awake && !tools.screen)
    tools.toggleScreen()
    #expect(tools.awake && tools.screen)
    #expect(types == ["PreventUserIdleSystemSleep", "PreventUserIdleDisplaySleep"])
    tools.toggleAwake()
    #expect(!tools.awake && tools.screen)
    #expect(released == [1])
    tools.toggleAwake()
    tools.shutdown()
    tools.shutdown()
    #expect(!tools.awake && !tools.screen)
    #expect(released.sorted() == [1, 2, 3])
    #expect(tools.error == nil)
  }

  @Test func failedCreationStaysOffAndCanBeRetried() {
    var results: [IOPMAssertionID?] = [nil, 0, 5]
    var released = [IOPMAssertionID]()
    let tools = PulseTools(
      create: { _, _ in results.removeFirst() },
      release: {
        released.append($0)
        return kIOReturnSuccess
      })
    for _ in 0..<2 {
      tools.toggleScreen()
      #expect(!tools.screen && tools.error != nil)
    }
    tools.toggleScreen()
    #expect(tools.screen && tools.error == nil)
    tools.toggleScreen()
    #expect(!tools.screen && released == [5])
  }

  @Test func failedReleaseRetainsTheHandleForRetry() {
    var released = [IOPMAssertionID]()
    let tools = PulseTools(
      create: { _, _ in 7 },
      release: {
        released.append($0)
        return released.count == 1 ? kIOReturnError : kIOReturnSuccess
      })
    tools.toggleAwake()
    tools.toggleAwake()
    #expect(tools.awake && tools.error != nil)
    tools.toggleAwake()
    #expect(!tools.awake && tools.error == nil)
    #expect(released == [7, 7])
  }

  @Test func droppingTheModelReleasesRemainingAssertions() {
    var released = [IOPMAssertionID]()
    var tools: PulseTools? = PulseTools(
      create: { _, _ in 13 },
      release: {
        released.append($0)
        return kIOReturnSuccess
      })
    tools?.toggleScreen()
    tools = nil
    #expect(released == [13])
  }
}
