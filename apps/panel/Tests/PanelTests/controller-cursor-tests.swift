import AppKit
import Testing

@testable import Panel

@MainActor
private final class CursorProbe {
  enum Action: Equatable {
    case detach, hide
    case warp(CGPoint)
    case attach, show
  }

  var active = true
  var failure: Action?
  var actions: [Action] = []

  func makeCursor() -> ControllerCursor {
    let cursor = ControllerCursor()
    cursor.foreground = { self.active }
    cursor.associate = { self.record($0 ? .attach : .detach) }
    cursor.hide = { self.record(.hide) }
    cursor.show = { self.record(.show) }
    cursor.warp = { self.record(.warp($0)) }
    return cursor
  }

  private func record(_ action: Action) -> CGError {
    actions.append(action)
    return action == failure ? .failure : .success
  }
}

@Test @MainActor func controllerDetachesOnceAndRestoresAtTheReturnPoint() {
  let probe = CursorProbe()
  let cursor = probe.makeCursor()
  let home = CGPoint(x: -28, y: 402)
  #expect(cursor.capture(at: .zero))
  #expect(!cursor.capture(at: .zero))
  #expect(probe.actions == [.detach, .hide])
  #expect(cursor.release(at: home))
  #expect(cursor.release(at: home))
  #expect(probe.actions == [.detach, .hide, .warp(home), .attach, .show])
  #expect(!cursor.captured)
}

@Test @MainActor func backgroundHandoffParksOnEveryMoveWithoutTakingFocus() {
  let probe = CursorProbe()
  probe.active = false
  let cursor = probe.makeCursor()
  let anchor = CGPoint(x: -460, y: 180)
  #expect(cursor.capture(at: anchor))
  #expect(cursor.hold())
  #expect(cursor.hold())
  #expect(cursor.release(at: .zero))
  #expect(!cursor.hold())
  #expect(
    probe.actions == [.hide, .warp(anchor), .warp(anchor), .warp(anchor), .warp(.zero), .show])
}

@Test @MainActor func deniedDetachmentStillParksAndReleases() {
  let probe = CursorProbe()
  probe.failure = .detach
  let cursor = probe.makeCursor()
  #expect(cursor.capture(at: .zero))
  #expect(cursor.release())
  #expect(probe.actions == [.detach, .hide, .warp(.zero), .show])
}

@Test @MainActor func failedHideNeverCausesAnExtraShow() {
  let probe = CursorProbe()
  probe.active = false
  probe.failure = .hide
  let cursor = probe.makeCursor()
  #expect(cursor.capture(at: .zero))
  #expect(cursor.release())
  #expect(probe.actions == [.hide, .warp(.zero)])
}

@Test @MainActor func failedParkKeepsOrReturnsLocalControl() {
  let probe = CursorProbe()
  let cursor = probe.makeCursor()
  probe.active = false
  probe.failure = .warp(.zero)
  #expect(!cursor.capture(at: .zero))
  #expect(!cursor.captured)
  #expect(probe.actions == [.hide, .warp(.zero), .show])
  probe.failure = nil
  #expect(cursor.capture(at: .zero))
  probe.failure = .warp(.zero)
  #expect(!cursor.hold())
  #expect(cursor.release())
  #expect(!cursor.captured)
}

@Test @MainActor func releaseStillReconnectsAfterFocusLossAndFailedWarp() {
  let probe = CursorProbe()
  let cursor = probe.makeCursor()
  #expect(cursor.capture(at: .zero))
  probe.active = false
  probe.failure = .warp(.zero)
  #expect(!cursor.release(at: .zero))
  #expect(probe.actions == [.detach, .hide, .warp(.zero), .attach, .show])
  #expect(!cursor.captured)
}

@Test @MainActor func disposingCursorBalancesCapture() {
  let probe = CursorProbe()
  do {
    let cursor = probe.makeCursor()
    #expect(cursor.capture(at: .zero))
    #expect(probe.actions == [.detach, .hide])
  }
  #expect(probe.actions == [.detach, .hide, .attach, .show])
}

@Test @MainActor func recoveryRetriesOnlyUnfinishedOperations() {
  for failure in [CursorProbe.Action.attach, .show] {
    let probe = CursorProbe()
    let cursor = probe.makeCursor()
    #expect(cursor.capture(at: .zero))
    probe.failure = failure
    #expect(!cursor.release())
    #expect(!cursor.capture(at: .zero))
    probe.failure = nil
    #expect(cursor.release())
    #expect(probe.actions == [.detach, .hide, .attach, .show, failure])
    #expect(cursor.capture(at: .zero))
    #expect(cursor.release())
  }
}
