import AppKit
import CoreMedia
import LinkKit
import ScreenCaptureKit
import Testing

@testable import Panel

@Suite @MainActor struct PreviewTransitionTests {
  typealias Target = PreviewTransition.Target
  typealias Layout = PreviewTransition.Layout

  @Test func aStagedCheckExpiresWithThePreloadAndRejectsInterveningClicks() {
    let start = ContinuousClock.now
    func reusable(_ elapsed: Int, click: Double = 1) -> Bool {
      PreviewTransition.recentCheck(
        at: start, now: start + .milliseconds(elapsed), sinceClick: click)
    }
    #expect(reusable(0))
    #expect(reusable(44))
    #expect(reusable(45))
    #expect(reusable(249))
    #expect(!reusable(250))
    #expect(!reusable(205, click: 0.1))
    #expect(!reusable(100, click: 0.1))
    #expect(!reusable(30, click: 0.01))
    #expect(!reusable(-1))
  }

  @Test func aQuickReturnRequiresTheSameWindowAndOnlyLiftJitter() {
    let frame = CGRect(x: 100, y: 100, width: 900, height: 600)
    let held = Target(pid: 12, frame: frame, point: CGPoint(x: 104, y: 200))
    func shifted(_ dx: CGFloat, _ dy: CGFloat = 0) -> Target {
      Target(pid: 12, frame: frame, point: CGPoint(x: 104 + dx, y: 200 + dy))
    }
    #expect(held.covers(held))
    #expect(held.covers(shifted(2)))
    #expect(held.covers(shifted(3, 4)))
    #expect(!held.covers(shifted(3, 4.1)))
    #expect(!held.covers(shifted(-5)))
    #expect(!held.covers(Target(pid: 13, frame: frame, point: held.point)))
    #expect(!held.covers(Target(pid: 12, frame: frame.offsetBy(dx: 1, dy: 0), point: held.point)))
    #expect(!held.covers(Target(pid: 12, frame: frame, point: held.point, selection: 23)))
  }

  @Test func aPendingReturnCannotKeepExtendingThePreviousTurn() {
    let completion = ContinuousClock.now
    var settlement = PreviewTransition.Settlement(completed: completion)
    #expect(settlement.deadline == completion + .milliseconds(95))
    for _ in 0..<2 {
      settlement.reserved = true
      #expect(settlement.deadline == completion + .milliseconds(250))
      settlement.reserved = false
      #expect(settlement.deadline == completion + .milliseconds(95))
    }
  }

  @Test(arguments: [199, 200])
  func aShiftedReturnStillUsesItsOwnFirstLift(_ age: Int) async {
    let fixture = Fixture()
    fixture.ready = true
    let pages = fixture.pages
    pages.refreshPreview(canReceive: true)
    await pages.checking?.value
    await fixture.turn()
    fixture.time += .milliseconds(30)
    fixture.transition.settling = fixture.target
    fixture.point.x += 2
    pages.moved(to: fixture.point)
    #expect(fixture.transition.cancellations == 0)
    fixture.delayLayout = true
    fixture.post(.began)
    fixture.post(.ended, 95)
    // No suspension between the qualifying packet and the reservation.
    #expect(fixture.transition.reserved)
    while fixture.layoutGate == nil { await Task.yield() }
    fixture.time += .milliseconds(age)
    fixture.layoutGate?.resume()
    await pages.pending?.value
    #expect(fixture.selected == (age < 200 ? [.next, .previous] : [.next]))
    #expect(fixture.transition.presented.count == (age < 200 ? 2 : 1))
    #expect(!fixture.transition.reserved && !fixture.transition.staged)
    pages.cancel()
  }

  @Test func standbyOrderRequiresTheSameWindowImmediatelyUnderneath() {
    let frame = CGRect(x: 40, y: 40, width: 600, height: 400)
    var lookups = 0
    func reusable(
      _ id: CGWindowID?, visible: Bool = true, moved: Bool = false, below: Int = 18
    ) -> Bool {
      PreviewTransition.canReuseOrder(
        standby: id, owner: 18, visible: visible, frame: frame,
        expected: moved ? frame.offsetBy(dx: 1, dy: 0) : frame
      ) {
        lookups += 1
        return below
      }
    }
    #expect(!reusable(nil))
    #expect(!reusable(19))
    #expect(!reusable(18, visible: false))
    #expect(!reusable(18, moved: true))
    #expect(lookups == 0)
    #expect(!reusable(18, below: 0))
    #expect(!reusable(18, below: 19))
    #expect(reusable(18))
    #expect(lookups == 3)
  }

  @Test func standbySizesOnlyAnEmptyHiddenWindow() {
    _ = NSApplication.shared
    let panel = NSPanel(
      contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered, defer: false)
    let view = NSImageView()
    panel.contentView = view
    let frame = CGRect(x: 40, y: 40, width: 600, height: 400)
    PreviewTransition.prepareStandbyPanel(panel, frame: frame)
    #expect(panel.frame == frame)
    #expect(!panel.isVisible && !panel.isKeyWindow)
    #expect(view.image == nil)

    let image = NSImage(size: frame.size)
    view.image = image
    let moved = frame.offsetBy(dx: 20, dy: 10)
    PreviewTransition.prepareStandbyPanel(panel, frame: moved)
    #expect(panel.frame == frame)
    #expect(view.image === image)
    view.image = nil
    PreviewTransition.prepareStandbyPanel(panel, frame: moved)
    #expect(panel.frame == moved)
    #expect(!panel.isVisible && view.image == nil)
  }

  @Test func coldPresentationReservesTimeOnlyAfterLift() {
    #expect(PreviewTransition.frameWait(.milliseconds(67), afterLift: false) == .milliseconds(67))
    #expect(PreviewTransition.frameWait(.milliseconds(145), afterLift: true) == .milliseconds(95))
    #expect(PreviewTransition.frameWait(.milliseconds(51), afterLift: true) == .milliseconds(1))
    #expect(PreviewTransition.frameWait(.milliseconds(50), afterLift: true) == .zero)
    #expect(PreviewTransition.frameWait(.milliseconds(7), afterLift: true) == .zero)
  }

  @Test(arguments: [94, 95, 138, 199, 200])
  func coldFrameBudgetNeverExtendsAnUnfinishedTurn(age: Int) async {
    let fixture = Fixture()
    fixture.transition.token = nil
    fixture.post(.began)
    fixture.post(.changed, -55)
    fixture.post(.ended)
    await fixture.pages.pending?.value
    fixture.time += .milliseconds(age)
    fixture.post(.changed, -25)
    await fixture.pages.pending?.value
    let expected = Duration.milliseconds(max(0, 95 - age))
    #expect(fixture.transition.frameWaits == (age < 200 ? [expected] : []))
    #expect(fixture.selected == (age < 200 ? [.next] : []))
  }

  @Test func firstRefreshUsesOnlyTheRemainingCaptureBudget() {
    let now = ContinuousClock.now
    func wait(_ refresh: Int?, budget: Int = 130) -> Duration {
      PreviewTransition.refreshWait(
        now: now, refresh: refresh.map { now + .milliseconds($0) },
        deadline: now + .milliseconds(budget))
    }
    #expect(wait(nil) == .zero)
    #expect(wait(-1) == .zero)
    #expect(wait(16) == .milliseconds(16))
    #expect(wait(16, budget: 3) == .milliseconds(3))
    #expect(wait(16, budget: -1) == .zero)
  }

  @Test(arguments: [199, 200, 201])
  func firstRefreshCannotExtendLiftDeadline(_ age: Int) async {
    let fixture = Fixture()
    fixture.transition.duringCapture = { fixture.time += .milliseconds(age) }
    await fixture.turn()
    #expect(fixture.selected == (age < 200 ? [.next] : []))
    #expect(fixture.transition.finished == [7])
  }

  private func pixel() -> CVPixelBuffer? {
    var buffer: CVPixelBuffer?
    let status = CVPixelBufferCreate(nil, 2, 2, kCVPixelFormatType_32BGRA, nil, &buffer)
    return status == kCVReturnSuccess ? buffer : nil
  }

  @Test func aLateFrameFromTheCoveredIntervalCannotSeedTheNextTurn() throws {
    let frames = PreviewFrames()
    let partial = try #require(pixel())
    let settled = try #require(pixel())
    let covered = mach_absolute_time()
    frames.receive(partial, at: covered)
    #expect(!frames.needsFrame)

    frames.discard(stop: false)
    frames.receive(partial, at: covered)
    #expect(frames.needsFrame && frames.claimRecovery())
    frames.receive(settled, at: mach_absolute_time())
    #expect(!frames.needsFrame)
    var usedSettled = false
    _ = frames.image { input in
      usedSettled = input === settled
      return nil
    }
    #expect(usedSettled)
  }

  @Test func anUncoveredTurnRejectsEarlyFramesAndStillsAcrossASelectionChange() throws {
    let frames = PreviewFrames()
    let stream = try #require(pixel())
    let context = try #require(
      CGContext(
        data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let still = try #require(context.makeImage())
    let boundary =
      mach_absolute_time()
      + CMClockConvertHostTimeToSystemUnits(
        CMTime(value: 60, timescale: 1))
    #expect(frames.refillDelay == .zero)
    frames.discard(stop: false, notBefore: boundary)
    frames.checkSelection(25)
    frames.checkSelection(24)
    #expect(frames.refillDelay > .zero)
    frames.receive(stream, at: boundary - 1)
    frames.supplyIfEmpty(still, page: 24, requestedAt: boundary - 1)
    #expect(frames.needsFrame && frames.image() == nil)

    frames.receive(stream, at: boundary)
    #expect(!frames.needsFrame)
    frames.discard(stop: false, notBefore: boundary + 1)
    frames.supplyIfEmpty(still, page: 24, requestedAt: boundary)
    #expect(frames.needsFrame)
    frames.supplyIfEmpty(still, page: 24, requestedAt: boundary + 1)
    #expect(frames.image() === still)
  }

  @Test func captureStopDuringConversionRetiresTheFeedOnce() async throws {
    let surface = try #require(pixel())
    let error = NSError(
      domain: SCStreamError.errorDomain, code: SCStreamError.Code.systemStoppedStream.rawValue)
    var stopped = [ObjectIdentifier]()
    let frames = PreviewFrames { source, _ in stopped.append(ObjectIdentifier(source)) }
    frames.receive(surface, at: mach_absolute_time())
    let context = try #require(
      CGContext(
        data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let still = try #require(context.makeImage())
    let result = frames.image { _ in
      frames.stopped(with: error)
      return still
    }
    frames.stopped(with: error)
    frames.receive(surface, at: mach_absolute_time())
    frames.supplyIfEmpty(still, requestedAt: mach_absolute_time())
    #expect(result == nil && frames.image() == nil)
    #expect(!frames.needsFrame && !frames.claimRecovery())
    let old = PreviewFrames { source, _ in stopped.append(ObjectIdentifier(source)) }
    old.discard(stop: true)
    old.stopped(with: error)
    for _ in 0..<50 where stopped.isEmpty { try await Task.sleep(for: .milliseconds(2)) }
    #expect(stopped == [ObjectIdentifier(frames)])
  }

  @Test func onlyAnExplicitStopOfTheCurrentStreamDisablesPreviewCapture() throws {
    let suite = "panel.preview.stop." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let current = PreviewFrames()
    let old = PreviewFrames()
    let domain = SCStreamError.errorDomain
    let stop = SCStreamError.Code.userStopped.rawValue
    let denied = SCStreamError.Code.userDeclined.rawValue
    let interrupted = SCStreamError.Code.systemStoppedStream.rawValue
    for (source, errorDomain, code, enabled) in [
      (old, domain, stop, true), (current, domain, interrupted, true),
      (current, "different.error", stop, true), (current, domain, stop, false),
      (current, domain, denied, false),
    ] {
      defaults.set(true, forKey: PreviewTransition.key)
      defaults.set(true, forKey: PreviewTransition.readyKey)
      var released = false
      PreviewTransition.handleStop(
        source, current: current, error: NSError(domain: errorDomain, code: code),
        defaults: defaults
      ) { released = true }
      #expect(released == (source === current))
      #expect(defaults.bool(forKey: PreviewTransition.key) == enabled)
      #expect(defaults.bool(forKey: PreviewTransition.readyKey))
    }
  }

  @Test func delayedStreamCannotReplaceANewerCounterAfterStandbyRecovery() throws {
    let context = try #require(
      CGContext(
        data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let still = try #require(context.makeImage())
    let earlier = try #require(pixel())
    let current = try #require(pixel())
    let frames = PreviewFrames()
    frames.checkSelection(24)
    let request = mach_absolute_time()
    frames.supplyIfEmpty(still, page: 24, requestedAt: request)
    frames.receive(earlier, at: request - 1)
    #expect(frames.image() === still)

    frames.receive(current, at: request + 2)
    frames.receive(earlier, at: request + 1)
    var usedCurrent = false
    _ = frames.image { input in
      usedCurrent = input === current
      return nil
    }
    #expect(usedCurrent)
    frames.receive(nil, at: request + 3)
    #expect(frames.needsFrame)
    frames.receive(current, at: request + 2)
    frames.supplyIfEmpty(still, page: 24, requestedAt: request + 1)
    #expect(frames.needsFrame)
    frames.supplyIfEmpty(still, page: 24, requestedAt: request + 4)
    #expect(frames.image() === still)
  }

  @Test func frameConversionRetriesOnlyTheNextLiveSurface() throws {
    let first = try #require(pixel())
    let next = try #require(pixel())

    let context = try #require(
      CGContext(
        data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let old = try #require(context.makeImage())
    let fresh = try #require(context.makeImage())
    enum Scenario: CaseIterable {
      case current, replaced, twice, changedSelection, discarded, stopped, stoppedDuringRetry
    }
    for scenario in Scenario.allCases {
      let frames = PreviewFrames()
      frames.checkSelection(22)
      frames.receive(first, at: mach_absolute_time())
      var calls = 0
      let result = frames.image { input in
        calls += 1
        if calls == 1 {
          #expect(input === first)
          switch scenario {
          case .current: return old
          case .changedSelection: frames.checkSelection(24)
          case .discarded: frames.discard(stop: false)
          case .stopped: frames.discard(stop: true)
          default: break
          }
          frames.receive(next, at: mach_absolute_time())
          return old
        }
        #expect(input === next)
        if scenario == .twice { frames.receive(first, at: mach_absolute_time()) }
        if scenario == .stoppedDuringRetry { frames.discard(stop: true) }
        return fresh
      }
      let retried = [.replaced, .twice, .stoppedDuringRetry].contains(scenario)
      #expect(calls == (retried ? 2 : 1))
      switch scenario {
      case .current: #expect(result === old)
      case .replaced: #expect(result === fresh)
      default: #expect(result == nil)
      }
    }
  }

  @Test(arguments: [false, true])
  func anUnreadableSurfaceAllowsAValidatedStandbyRefill(onRetry: Bool) throws {
    let first = try #require(pixel())
    let replacement = try #require(pixel())
    let frames = PreviewFrames()
    frames.checkSelection(22)
    let early = mach_absolute_time()
    frames.receive(first, at: early + 1)
    let still = try #require(frames.image())
    var attempts = 0
    let result = frames.image { pixel in
      attempts += 1
      if onRetry, pixel === first {
        frames.receive(replacement, at: early + 2)
        return still
      }
      return nil
    }
    #expect(result == nil)
    #expect(attempts == (onRetry ? 2 : 1))
    #expect(frames.needsFrame && frames.claimRecovery())
    frames.supplyIfEmpty(still, page: 22, requestedAt: early)
    frames.supplyIfEmpty(still, page: 24, requestedAt: early + 3)
    #expect(frames.needsFrame)
    frames.supplyIfEmpty(still, page: 22, requestedAt: early + 3)
    #expect(frames.image() === still)
    #expect(!frames.claimRecovery())
  }

  @Test func failedConversionCanRefillImmediatelyWithoutWaitingForAnotherPoll() throws {
    let surface = try #require(pixel())
    let frames = PreviewFrames()
    frames.checkSelection(22)
    let tick = mach_absolute_time()
    frames.receive(surface, at: tick)
    let valid = try #require(frames.image())
    var refills = 0
    func refill() {
      refills += 1
      #expect(frames.needsFrame)
    }
    let result = frames.image(converting: { _ in nil }, refill: refill)
    #expect(result == nil && refills == 1)
    // Polling an already empty slot must not start a second request.
    #expect(frames.image(refill: refill) == nil && refills == 1)
    frames.supplyIfEmpty(valid, page: 22, requestedAt: tick + 1)
    #expect(frames.image(refill: refill) === valid && refills == 1)
    frames.receive(surface, at: tick + 2)
    _ = frames.image(
      converting: { _ in
        frames.discard(stop: true)
        return nil
      }, refill: refill)
    #expect(refills == 1)
  }

  @Test func conversionFailureDoesNotDiscardANewerTickOnTheSameBuffer() throws {
    let surface = try #require(pixel())
    let frames = PreviewFrames()
    frames.checkSelection(22)
    let tick = mach_absolute_time()
    frames.receive(surface, at: tick)
    let valid = try #require(frames.image())
    var attempts = 0
    let recovered = frames.image { _ in
      attempts += 1
      if attempts == 1 {
        frames.receive(surface, at: tick + 1)
        return nil
      }
      return valid
    }
    #expect(attempts == 2)
    #expect(recovered === valid)
    #expect(!frames.needsFrame)
  }

  @Test func failedConversionCannotEvictANewerSurface() throws {
    let first = try #require(pixel())
    let second = try #require(pixel())
    let third = try #require(pixel())
    let frames = PreviewFrames()
    frames.checkSelection(22)
    frames.receive(first, at: mach_absolute_time())
    var attempts = 0
    let result = frames.image { input in
      attempts += 1
      frames.receive(input === first ? second : third, at: mach_absolute_time())
      return nil
    }
    #expect(result == nil && attempts == 2)
    #expect(!frames.needsFrame && !frames.claimRecovery())
    var usedThird = false
    _ = frames.image { input in
      usedThird = input === third
      return nil
    }
    #expect(usedThird)
  }

  @Test func idleStartupCanRecoverOnceWithoutASelectionChange() throws {
    let frames = PreviewFrames()
    #expect(!frames.claimRecovery())
    frames.checkSelection(22)
    #expect(frames.claimRecovery())
    frames.checkSelection(22)
    #expect(!frames.claimRecovery())

    let context = try #require(
      CGContext(
        data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let image = try #require(context.makeImage())
    frames.supplyIfEmpty(image, page: 22, requestedAt: mach_absolute_time())
    #expect(frames.image() === image)
    #expect(!frames.claimRecovery())
    frames.checkSelection(24)
    #expect(frames.image() == nil && frames.claimRecovery())
    frames.discard(stop: true)
    #expect(!frames.claimRecovery())
  }

  @Test func refreshOnlyFillsAnEmptyLiveSlot() throws {
    let frames = PreviewFrames()
    let context = try #require(
      CGContext(
        data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let first = try #require(context.makeImage())
    context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
    let second = try #require(context.makeImage())
    #expect(frames.needsFrame && !frames.claimRecovery())
    frames.supplyIfEmpty(first, requestedAt: mach_absolute_time())
    frames.supplyIfEmpty(second, requestedAt: mach_absolute_time())
    #expect(frames.image() === first)
    #expect(!frames.needsFrame)
    frames.discard(stop: false)
    #expect(frames.needsFrame && frames.claimRecovery() && frames.image() == nil)
    frames.supplyIfEmpty(second, page: 26, requestedAt: mach_absolute_time())
    frames.checkSelection(26)
    #expect(frames.image() === second && !frames.claimRecovery())
    frames.checkSelection(27)
    #expect(frames.image() == nil && frames.claimRecovery())
    frames.supplyIfEmpty(first, page: 27, requestedAt: mach_absolute_time())
    #expect(frames.image() === first)
    frames.discard(stop: true)
    frames.supplyIfEmpty(first, requestedAt: mach_absolute_time())
    #expect(!frames.needsFrame && !frames.claimRecovery() && frames.image() == nil)
  }

  @Test(arguments: [false, true])
  func aLateStillCannotOutliveInvalidationOfTheSamePage(discard: Bool) throws {
    let context = try #require(
      CGContext(
        data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let stale = try #require(context.makeImage())
    let current = try #require(context.makeImage())
    let frames = PreviewFrames()
    frames.checkSelection(22)
    let started = mach_absolute_time()
    if discard {
      frames.discard(stop: false)
    } else {
      frames.checkSelection(24)
    }
    frames.checkSelection(22)
    frames.supplyIfEmpty(stale, page: 22, requestedAt: started)
    #expect(frames.image() == nil && frames.claimRecovery())
    frames.supplyIfEmpty(current, page: 22, requestedAt: mach_absolute_time())
    #expect(frames.image() === current && !frames.claimRecovery())
  }

  @Test func aDelayedStartupStillCannotRestoreThePreviousCounter() throws {
    let context = try #require(
      CGContext(
        data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let stale = try #require(context.makeImage())
    let current = try #require(context.makeImage())
    let frames = PreviewFrames()
    frames.supplyIfEmpty(stale, requestedAt: mach_absolute_time())
    #expect(frames.image() === stale)
    frames.checkSelection(22)
    #expect(frames.needsFrame)
    frames.checkSelection(24)
    frames.checkSelection(nil)
    frames.supplyIfEmpty(stale, page: 22, requestedAt: mach_absolute_time())
    #expect(frames.needsFrame)
    frames.supplyIfEmpty(stale, requestedAt: mach_absolute_time())
    #expect(frames.needsFrame)
    frames.supplyIfEmpty(current, page: 24, requestedAt: mach_absolute_time())
    #expect(frames.image() === current)
    frames.discard(stop: true)
    frames.supplyIfEmpty(current, page: 24, requestedAt: mach_absolute_time())
    #expect(frames.image() == nil)
  }

  @Test(arguments: [false, true])
  func aSelectionChangeRecoversBeforeTheFirstTurn(stillArrived: Bool) throws {
    let context = try #require(
      CGContext(
        data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let image = try #require(context.makeImage())
    let frames = PreviewFrames()
    frames.checkSelection(22)
    frames.checkSelection(22)
    #expect(frames.claimRecovery())
    #expect(!frames.claimRecovery())
    if stillArrived { frames.supplyIfEmpty(image, page: 22, requestedAt: mach_absolute_time()) }
    frames.checkSelection(24)
    frames.supplyIfEmpty(image, page: 22, requestedAt: mach_absolute_time())
    #expect(frames.claimRecovery() && frames.image() == nil)
    frames.supplyIfEmpty(image, page: 24, requestedAt: mach_absolute_time())
    frames.checkSelection(24)
    frames.supplyIfEmpty(image, page: 22, requestedAt: mach_absolute_time())
    #expect(frames.image() === image && !frames.claimRecovery())
    frames.discard(stop: false)
    frames.supplyIfEmpty(image, page: 26, requestedAt: mach_absolute_time())
    frames.checkSelection(26)
    #expect(frames.image() === image && !frames.claimRecovery())
    frames.discard(stop: true)
    frames.checkSelection(26)
    #expect(!frames.claimRecovery() && frames.image() == nil)
  }

  @Test func aNewWindowCanUseAFreshStillBeforeTheStreamStarts() throws {
    let context = try #require(
      CGContext(
        data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let still = try #require(context.makeImage())
    let previous = PreviewFrames()
    previous.discard(stop: true)
    let resumed = PreviewFrames()
    previous.supplyIfEmpty(still, page: 19, requestedAt: mach_absolute_time())
    #expect(previous.image() == nil && resumed.image() == nil)
    resumed.supplyIfEmpty(still, page: 19, requestedAt: mach_absolute_time())
    resumed.checkSelection(19)
    #expect(resumed.image() === still)
    resumed.checkSelection(17)
    #expect(resumed.image() == nil && resumed.claimRecovery())
    let untagged = PreviewFrames()
    untagged.checkSelection(19)
    untagged.supplyIfEmpty(still, requestedAt: mach_absolute_time())
    #expect(untagged.image() == nil && untagged.claimRecovery())
  }

  @Test func startupStillExcludesChildWindowsAndUsesOnlyTheFittedRegion() throws {
    let frame = CGRect(x: 1470, y: 40, width: 834, height: 700)
    let target = Target(pid: 12, frame: frame, point: CGPoint(x: 1600, y: 100))
    let screen = CGRect(x: 1440, y: 0, width: 1440, height: 900)
    let layout = try #require(Layout(target: target, screen: screen, primaryHeight: 900, scale: 2))
    let config = layout.stillConfiguration()
    #expect(config.sourceRect == CGRect(x: 30, y: 40, width: 834, height: 700))
    #expect(config.width == 1668 && config.height == 1400)
    #expect(!config.includeChildWindows && !config.showsCursor && config.ignoreShadows)
    #expect(config.fileURL == nil)
    #expect(config.dynamicRange == .sdr && config.displayIntent == .local)
  }

  @Test func coordinatesRespectRetinaAndDisplaysAboveOrBelowThePrimary() throws {
    let frame = CGRect(x: 30, y: 50, width: 1050, height: 744)
    let target = Target(pid: 12, frame: frame, point: CGPoint(x: 80, y: 90))
    let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let retina = try #require(Layout(target: target, screen: primary, primaryHeight: 900, scale: 2))
    #expect(retina.local == frame)
    #expect(retina.window == CGRect(x: 30, y: 106, width: 1050, height: 744))
    #expect(retina.width == 2100 && retina.height == 1488)
    for origin in [CGPoint(x: 1440, y: -540), CGPoint(x: -2560, y: 900), CGPoint(x: 0, y: -1440)] {
      let other = CGRect(origin: origin, size: CGSize(width: 2560, height: 1440))
      let moved = frame.offsetBy(dx: other.minX, dy: primary.maxY - other.maxY)
      let external = Target(pid: 12, frame: moved, point: CGPoint(x: moved.midX, y: moved.midY))
      let layout = try #require(
        Layout(target: external, screen: other, primaryHeight: 900, scale: 1))
      #expect(layout.local == frame)
      #expect(
        layout.window == frame.offsetBy(dx: other.minX, dy: other.maxY - frame.maxY - frame.minY))
      #expect(layout.width == 1050 && layout.height == 744)
    }
  }

  @Test func rejectsOffscreenSpanningAndInvalidCrops() {
    let screen = CGRect(x: 0, y: 0, width: 3000, height: 2000)
    func layout(_ frame: CGRect, point: CGPoint = CGPoint(x: 100, y: 100), scale: CGFloat = 1)
      -> Layout?
    {
      Layout(
        target: Target(pid: 12, frame: frame, point: point), screen: screen, primaryHeight: 2000,
        scale: scale)
    }
    #expect(layout(.zero) == nil)
    #expect(layout(screen.offsetBy(dx: -1, dy: 0)) == nil)
    #expect(layout(screen.offsetBy(dx: 0, dy: 1)) == nil)
    #expect(layout(screen, point: CGPoint(x: 3020, y: 40)) == nil)
    #expect(layout(screen, scale: 0) == nil)
    #expect(layout(screen, scale: 2) == nil)
  }

  private final class Fake: PreviewTransitioning {
    var isEnabled = true
    var prepared = [Target]()
    var presented = [Target]()
    var frameWaits = [Duration]()
    var finished = [Int]()
    var cancellations = 0
    var token: Int? = 7
    var duringCapture: (() -> Void)?
    var duringPreload: (() -> Void)?
    var preloads = [Target]()
    var staged = false
    var settling: Target?
    var reserved = false
    func reserveCover(pid: pid_t, at point: CGPoint) -> Bool {
      guard let settling else { return false }
      reserved = settling.covers(Target(pid: pid, frame: settling.frame, point: point))
      return reserved
    }
    var readyAttempts = 0
    var awaitingImage = false
    func stageReady(pid: pid_t, at point: CGPoint) -> PreviewTransition.Stage {
      readyAttempts += 1
      if awaitingImage { return .pending }
      staged = prepared.last?.pid == pid && prepared.last?.frame.contains(point) == true
      return staged ? .staged : .unavailable
    }
    func preload(_ target: Target) async {
      preloads.append(target)
      staged = true
      let action = duringPreload
      duringPreload = nil
      await Task.yield()
      action?()
    }
    func discardPreload() {
      reserved = false
      staged = false
    }
    var lookups = [CGPoint]()
    func locate(pid: pid_t, at point: CGPoint) { lookups.append(point) }
    func prepare(_ target: Target) { prepared.append(target) }
    func present(_ target: Target, wait: Duration, afterLift: Bool) async -> Int? {
      frameWaits.append(PreviewTransition.frameWait(wait, afterLift: afterLift))
      reserved = false
      presented.append(target)
      let action = duringCapture
      duringCapture = nil
      await Task.yield()
      action?()
      return token
    }
    func finish(_ token: Int) { finished.append(token) }
    var uncovered = [Target]()
    func finishUncovered(_ target: Target) { uncovered.append(target) }
    var departures = 0
    func leavePreview() {
      departures += 1
      cancel()
    }
    func cancel() {
      staged = false
      reserved = false
      cancellations += 1
    }
  }

  @MainActor private final class Fixture {
    let transition = Fake()
    let workspace = NotificationCenter()
    var point = CGPoint(x: 124, y: 139)
    var pid: pid_t? = 12
    var time = ContinuousClock.now
    var selected = [PreviewSwipe.Direction?]()
    var forwardCount = 0
    var pan = false
    var ready = false
    var probes = 0
    var standbyProbes = 0
    var probePoint: CGPoint?
    var probeSelection: Int?
    var duringProbe: (() -> Void)?
    var beforeWrite: ((PreviewLift?) -> Bool)?
    var layoutGate: CheckedContinuation<Void, Never>?
    var delayLayout = false
    var target: Target {
      Target(pid: 12, frame: CGRect(x: 0, y: 0, width: 900, height: 600), point: point)
    }
    lazy var relay: InputRelay = {
      let gestures = NativeGestureReceiver(pages: pages, deliver: { _ in })
      return InputRelay(target: RemotePointer(gestures: gestures, post: { _ in }))
    }()
    lazy var pages = PreviewPageTurn(
      transition: transition,
      workspace: workspace,
      now: { [weak self] in self?.time ?? .now },
      active: { [weak self] in self?.pid },
      previewAt: { _ in 12 },
      keepReady: { [weak self] in self?.ready == true },
      fittedWindow: { [weak self] _, point in
        guard let self else { return nil }
        self.probes += 1
        // The pointer can also trigger a separate 120 ms dwell probe on entry.
        if point == nil { self.standbyProbes += 1 }
        self.probePoint = point
        self.duringProbe?()
        var target = self.target
        target.selection = self.probeSelection
        return self.pan ? nil : target
      },
      navigation: { [weak self] _, _ in
        if self?.delayLayout == true {
          await withCheckedContinuation { self?.layoutGate = $0 }
        }
        if self?.pan == true { return .scroll }
        return .spread(window: CGRect(x: 0, y: 0, width: 900, height: 600)) {
          [weak self] direction, lift in
          guard self?.beforeWrite?(lift) != false else { return false }
          self?.selected.append(direction)
          return true
        }
      })
    func activate(_ app: pid_t?) async {
      pid = app
      workspace.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
      await withCheckedContinuation { done in
        DispatchQueue.main.async { done.resume() }
      }
      await pages.checking?.value
    }
    func post(_ phase: CGScrollPhase, _ dx: Int = 0, y: Int = 0) {
      pages.observe(
        ScrollPacket(x: dx, y: y, phase: Int64(phase.rawValue)), at: point,
        forward: { [weak self] _ in self?.forwardCount += 1 },
        turn: { _ in Issue.record("Unexpected discrete swipe") })
    }
    func turn() async {
      post(.began)
      post(.changed, -90)
      post(.ended)
      await pages.pending?.value
    }
  }

  @Test(arguments: [0, 199, 200])
  func delayedVerticalFlickIncludesLiftMotionWithoutExtendingItsDeadline(_ age: Int) async {
    let fixture = Fixture()
    let begin = ScrollPacket(x: 0, y: -42, phase: 1).recordingContactTime(at: 1_000_000_000)
    let lift = ScrollPacket(x: 0, y: -21, phase: 4).recordingContactTime(at: 1_042_000_000)
    let pages = fixture.pages
    pages.observe(begin, at: fixture.point) { _ in Issue.record("Unexpected discrete swipe") }
    await pages.pending?.value
    fixture.time += .milliseconds(290)
    pages.observe(lift, at: fixture.point) { _ in Issue.record("Unexpected discrete swipe") }
    fixture.time += .milliseconds(age)
    await pages.pending?.value
    #expect(fixture.selected == (age < 200 ? [.next] : []))
  }

  @Test(arguments: [199, 200, 228])
  func delayedDestinationUsesTheFirstLiftAtWriteTime(_ age: Int) async {
    for held in [true, false] {
      let fixture = Fixture()
      let start = fixture.time
      var checked = false
      fixture.beforeWrite = { [weak fixture] lift in
        guard let fixture, let lift else { return false }
        if held {
          #expect(lift.time == nil)
          fixture.post(.ended)
        }
        #expect(lift.time == start)
        lift.record(at: start + .milliseconds(100))
        checked = true
        return lift.allowsTurn(at: start + .milliseconds(age))
      }
      fixture.post(.began)
      fixture.post(.changed, -95)
      if !held { fixture.post(.ended) }
      await fixture.pages.pending?.value
      #expect(checked)
      #expect(fixture.selected == (age < 200 ? [.next] : []))
      #expect(fixture.transition.finished == [7])
    }
  }

  @Test(arguments: [199, 200, 208])
  func coverAndPageLookupShareOneDeadlinePerLift(_ age: Int) async {
    let fixture = Fixture()
    fixture.ready = true
    let first = fixture.time
    fixture.transition.duringCapture = { fixture.time += .milliseconds(145) }
    var lifts = [ContinuousClock.Instant]()
    fixture.beforeWrite = { [weak fixture] lift in
      guard let fixture, let lift, let time = lift.time else { return false }
      if lifts.isEmpty { fixture.time += .milliseconds(age - 145) }
      lifts.append(time)
      return lift.allowsTurn(at: fixture.time)
    }
    await fixture.turn()
    #expect(fixture.selected == (age < 200 ? [.next] : []))

    // A new contact must not inherit the first deadline or replay a missed turn.
    fixture.point.x += 2
    fixture.pages.moved(to: fixture.point)
    fixture.post(.began)
    fixture.post(.changed, 95)
    fixture.post(.ended)
    await fixture.pages.pending?.value
    #expect(lifts == [first, first + .milliseconds(age)])
    #expect(fixture.selected == (age < 200 ? [.next, .previous] : [.previous]))
    #expect(fixture.transition.finished == [7, 7])
    #expect(fixture.forwardCount == 0)
  }

  @Test func earlyContactRenewsBeforeYieldingButDoesNotPrepareSynchronously() async {
    let fixture = Fixture()
    fixture.ready = true
    fixture.post(.mayBegin)
    #expect(fixture.transition.lookups == [fixture.point])
    #expect(fixture.transition.prepared.isEmpty && fixture.probes == 0)
    // A lock or pause may arrive before the layout check runs.
    fixture.pages.cancel()
    await Task.yield()
    #expect(fixture.transition.prepared.isEmpty && fixture.probes == 0)

    for enabled in [false, true] {
      let inactive = Fixture()
      inactive.transition.isEnabled = enabled
      if enabled { inactive.pid = nil }
      inactive.post(.mayBegin)
      await inactive.pages.dwell?.value
      #expect(inactive.transition.lookups.isEmpty && inactive.transition.prepared.isEmpty)
    }
  }

  @Test func aContactDoesNotFollowFocusToADifferentProcess() async {
    let fixture = Fixture()
    fixture.post(.mayBegin)
    fixture.pid = 23
    await fixture.pages.dwell?.value
    #expect(fixture.transition.lookups == [fixture.point])
    #expect(fixture.probes == 0 && fixture.transition.prepared.isEmpty)
  }

  @Test func anUncoveredTurnInvalidatesOnlyItsOwnWindowAfterWriting() async {
    enum Scenario: CaseIterable { case bare, held, expired, background, pan }
    for scenario in Scenario.allCases {
      let fixture = Fixture()
      fixture.ready = true
      if scenario != .held { fixture.transition.token = nil }
      if scenario == .background { fixture.pid = nil }
      if scenario == .pan { fixture.pan = true }
      if scenario == .expired {
        fixture.transition.duringCapture = { fixture.time += .milliseconds(200) }
      }
      fixture.beforeWrite = { [weak fixture] _ in
        #expect(fixture?.transition.uncovered.isEmpty == true)
        return true
      }
      await fixture.turn()
      #expect(fixture.transition.uncovered == (scenario == .bare ? [fixture.target] : []))
      #expect(fixture.transition.finished == (scenario == .held ? [7] : []))
      let written = scenario != .expired && scenario != .pan
      #expect(fixture.selected == (written ? [.next] : []))
    }
  }

  @Test func earlyContactPreparesOnlyTheVerifiedPointAndSelection() async {
    enum Scenario: CaseIterable { case fitted, zoomed, moved, leftPreview, cancelled }
    for scenario in Scenario.allCases {
      let fixture = Fixture()
      let pages = fixture.pages
      fixture.ready = true
      fixture.pan = scenario == .zoomed
      fixture.probeSelection = 21
      let point = fixture.point
      fixture.duringProbe = { [weak fixture] in
        switch scenario {
        case .moved: fixture?.point.x += 20
        case .leftPreview: fixture?.pid = nil
        case .cancelled: fixture?.pages.cancel()
        default: break
        }
      }
      fixture.post(.mayBegin)
      await pages.dwell?.value
      var expected = fixture.target
      expected.selection = 21
      #expect(fixture.probePoint == point)
      #expect(fixture.transition.prepared == (scenario == .fitted ? [expected] : []))
      #expect(fixture.transition.presented.isEmpty && fixture.selected.isEmpty)
    }
  }

  @Test(arguments: KeyboardLock.allCases)
  func entryRechecksStandbyBeforeTheNextPoll(_ lock: KeyboardLock) async {
    let fixture = Fixture()
    fixture.ready = true
    let relay = fixture.relay
    let allowed = UUID()
    let entering = UUID()
    let requests: Set<UUID> = [allowed, entering]
    relay.configure(routes: [], hosts: requests, mediaKeys: false)
    defer { relay.stop() }
    relay.updateKeyboard(localSecure: false, securePeers: lock.remote ? [entering] : [])
    relay.refreshPreview(requests: requests, localSecure: false)
    await fixture.pages.checking?.value
    #expect(fixture.transition.prepared == [fixture.target])
    relay.secureInput = { lock.local }
    relay.receive(.enter(0.5, .full), from: entering, previewRequests: requests)
    #expect(relay.receiving == entering && fixture.transition.cancellations == 1)
    relay.receive(.leave(0.5), from: entering)
    relay.secureInput = { false }
    relay.receive(.enter(0.5, .full), from: allowed, previewRequests: requests)
    await fixture.pages.checking?.value
    #expect(relay.receiving == allowed && fixture.transition.prepared.count == 2)
    #expect(fixture.selected.isEmpty && fixture.transition.presented.isEmpty)
  }

  @Test func preparingBeforeContactRequiresBothSettingsAndAnEligibleSender() async {
    let fixture = Fixture()
    let peer = UUID()
    let other = UUID()
    let relay = fixture.relay
    relay.configure(routes: [], hosts: [peer], mediaKeys: false)
    func poll(_ id: UUID, secure: Bool = false) async {
      relay.refreshPreview(requests: [id], localSecure: secure)
      await fixture.pages.checking?.value
    }
    await poll(peer)
    fixture.ready = true
    fixture.transition.isEnabled = false
    await poll(peer)
    fixture.transition.isEnabled = true
    await poll(other)
    await poll(peer, secure: true)
    relay.updateKeyboard(localSecure: false, securePeers: [peer])
    await poll(peer)
    relay.updateKeyboard(localSecure: false, securePeers: [])
    fixture.pid = nil
    await poll(peer)
    #expect(fixture.probes == 0)
    fixture.pid = 12
    await poll(peer)
    await poll(peer)
    #expect(fixture.probes == 1)
    #expect(fixture.transition.prepared == [fixture.target])
    #expect(fixture.selected.isEmpty && fixture.transition.presented.isEmpty)
    // Link uses stop for lock, sleep, user pause and shutdown, even before entry.
    relay.stop()
    #expect(fixture.transition.cancellations == 1)
    await poll(peer)
    #expect(fixture.probes == 1)
  }

  @Test func refocusRechecksTheLayoutBeforeTheNextReceiverPoll() async {
    let fixture = Fixture()
    fixture.pid = nil
    fixture.ready = true
    let pages = fixture.pages
    pages.refreshPreview(canReceive: true)
    #expect(fixture.probes == 0)
    await fixture.activate(12)
    #expect(fixture.transition.prepared == [fixture.target])
    await fixture.activate(nil)
    #expect(fixture.transition.cancellations == 1)
    fixture.point.x += 20
    await fixture.activate(12)
    #expect(fixture.transition.prepared.count == 2)
    #expect(fixture.transition.prepared.last == fixture.target)
    await fixture.activate(12)
    #expect(fixture.probes == 2)
    await fixture.activate(nil)
    fixture.pan = true
    await fixture.activate(12)
    #expect(fixture.probes == 4 && fixture.transition.prepared.count == 2)
    // Both departures and the unsuccessful AX retry must drop all pixels.
    #expect(fixture.transition.departures == 3)
    pages.cancel()
  }

  @Test func refocusCanRecoverFromOneMissingLayoutWithoutUsingTheOldTarget() async {
    let fixture = Fixture()
    fixture.ready = true
    let pages = fixture.pages
    let original = fixture.target
    pages.refreshPreview(canReceive: true)
    await pages.checking?.value
    await fixture.activate(nil)
    fixture.point.y += 32
    fixture.duringProbe = { [weak fixture] in
      fixture?.pan = fixture?.probes == 2
    }
    await fixture.activate(12)
    #expect(fixture.probes == 3)
    #expect(fixture.transition.lookups == [original.point])
    #expect(fixture.transition.prepared == [original, fixture.target])
    pages.cancel()
  }

  @Test func activationCannotRestartARevokedOrDisabledCapture() async {
    for action in 0...3 {
      let fixture = Fixture()
      fixture.ready = true
      fixture.pid = nil
      let pages = fixture.pages
      pages.refreshPreview(canReceive: true)
      switch action {
      case 0: pages.cancel()
      case 1: pages.refreshPreview(canReceive: false)
      case 2: fixture.ready = false
      default: fixture.transition.isEnabled = false
      }
      await fixture.activate(12)
      #expect(fixture.probes == 0 && fixture.transition.prepared.isEmpty)
    }
  }

  @Test func returningToPreviewCannotCommitThePreviousContact() async {
    let fixture = Fixture()
    fixture.ready = true
    let pages = fixture.pages
    pages.refreshPreview(canReceive: true)
    await pages.checking?.value
    fixture.delayLayout = true
    fixture.post(.began, -90)
    while fixture.layoutGate == nil { await Task.yield() }
    fixture.post(.ended)
    let old = pages.pending
    await fixture.activate(nil)
    await fixture.activate(12)
    fixture.layoutGate?.resume()
    await old?.value
    #expect(fixture.selected.isEmpty && fixture.transition.presented.isEmpty)
    fixture.delayLayout = false
    await fixture.turn()
    #expect(fixture.selected == [.next])
    #expect(fixture.transition.prepared.count == 2)
    pages.cancel()
  }

  @Test func standbyRejectsLateLayoutAndStopsOnLossOfEligibility() async {
    for interruption in 0...5 {
      let fixture = Fixture()
      fixture.ready = true
      let pages = fixture.pages
      fixture.duringProbe = { [weak fixture] in
        switch interruption {
        case 0: fixture?.pages.refreshPreview(canReceive: false)
        case 1: fixture?.pid = nil
        case 2: fixture?.ready = false
        case 3: fixture?.transition.isEnabled = false
        case 4: fixture?.pan = true
        default: fixture?.pages.cancel()
        }
      }
      pages.refreshPreview(canReceive: true)
      await pages.checking?.value
      #expect(fixture.probes == 1 && fixture.transition.prepared.isEmpty)
      #expect(fixture.transition.cancellations == 1)
    }
  }

  @Test func standbyRenewalRechecksOnlyTheActiveSenderWhenReceiverPollsStall() async throws {
    enum Case: CaseIterable {
      case eligible, replaced, disconnected, revoked, localSecure, peerSecure, duringProbe
      case zoomed, inactive, disabled, moving
    }
    let peer = UUID()
    var trials: [(Case, Fixture, Task<Void, Never>)] = []
    defer { for (_, fixture, _) in trials { fixture.relay.stop() } }
    for trial in Case.allCases {
      let fixture = Fixture()
      fixture.ready = true
      fixture.probeSelection = 21
      let relay = fixture.relay
      relay.secureInput = { false }
      relay.configure(routes: [], hosts: [peer], mediaKeys: false)
      relay.refreshPreview(requests: [peer], localSecure: false)
      await fixture.pages.checking?.value
      #expect(fixture.pages.standbyRenewal == nil)
      relay.receive(.enter(0.5, .full), from: peer, previewRequests: [peer])
      await fixture.pages.checking?.value
      let pending = try #require(fixture.pages.standbyRenewal)
      trials.append((trial, fixture, pending))
      fixture.probeSelection = 23
      switch trial {
      case .eligible:
        fixture.duringProbe = { [weak fixture] in
          if fixture?.probePoint == nil { fixture?.time += .seconds(1) }
        }
      case .replaced:
        relay.refreshPreview(requests: [peer], localSecure: false)
        #expect(pending.isCancelled)
      case .disconnected: relay.drop(peer)
      case .revoked: relay.refreshPreview(requests: [], localSecure: false)
      case .localSecure: relay.secureInput = { true }
      case .peerSecure: relay.updateKeyboard(localSecure: false, securePeers: [peer])
      case .duringProbe:
        fixture.duringProbe = { [weak fixture, weak relay] in
          if fixture?.probePoint == nil { relay?.secureInput = { true } }
        }
      case .zoomed: fixture.pan = true
      case .inactive: await fixture.activate(nil)
      case .disabled: fixture.ready = false
      case .moving:
        fixture.post(.began, -12)
        await fixture.pages.pending?.value
      }
      fixture.time += .milliseconds(1250)
    }
    for (trial, fixture, pending) in trials {
      await pending.value
      await fixture.pages.standbyRenewal?.value
      await fixture.pages.checking?.value
      let renewed = trial == .eligible || trial == .replaced
      // A contact prepares its own window without a standby selection.
      let expected: [Int?] =
        switch trial {
        case .eligible: [21, 23, 23]
        case .replaced: [21, 23]
        case .moving: [21, nil]
        default: [21]
        }
      #expect(fixture.transition.prepared.map(\.selection) == expected, "\(trial)")
      let checked = renewed || trial == .duringProbe || trial == .zoomed
      let count = trial == .eligible ? 3 : (checked ? 2 : 1)
      #expect(fixture.standbyProbes == count, "\(trial)")
      #expect(fixture.pages.standbyRenewal == nil)
      #expect(fixture.selected.isEmpty && fixture.transition.presented.isEmpty)
    }
  }

  @Test func receiverRenewsTheSelectedSpreadWhileWirelessInputIsIdle() async throws {
    let fixture = Fixture()
    fixture.ready = true
    fixture.probeSelection = 21
    let peer = UUID()
    var extra = 0
    let gestures = NativeGestureReceiver(
      pages: fixture.pages, isPreview: { true }, deliver: { _ in extra += 1 })
    let pointer = RemotePointer(
      gestures: gestures, bounds: { CGRect(x: 0, y: 0, width: 900, height: 601) },
      post: { if $0.type != .mouseMoved { Issue.record("Unexpected scroll") } })
    let relay = InputRelay(target: pointer)
    defer { relay.stop() }
    relay.secureInput = { false }
    relay.configure(routes: [], hosts: [peer], mediaKeys: false)
    relay.receive(.enter(0.5, .full), from: peer, previewRequests: [peer])
    await fixture.pages.checking?.value

    func swipe(_ delta: Int, lift: CGEventTimestamp) async {
      relay.receive(.scroll(.init(x: 0, y: 0, phase: 1)), from: peer)
      relay.receive(.scroll(.init(x: 0, y: delta, phase: 2)), from: peer)
      let end = ScrollPacket(x: 0, y: 0, phase: 4).recordingContactTime(at: lift)
      relay.receive(.scroll(end), from: peer)
      await fixture.pages.pending?.value
    }
    await swipe(95, lift: 1_000_000_000)
    #expect(fixture.selected == [.previous])

    // Only the normal 250 ms receiver poll runs between swipes. Go past
    // the 1.6 s stream lifetime without a pointer move or tentative touch.
    fixture.probeSelection = 19
    for _ in 1...9 {
      fixture.time += .milliseconds(250)
      relay.refreshPreview(requests: [peer], localSecure: false)
      await fixture.pages.checking?.value
    }
    #expect(fixture.transition.prepared.map(\.selection) == [21, 19, 19, 19, 19])
    #expect(fixture.selected == [.previous])

    let lift: CGEventTimestamp = 3_250_000_000
    await swipe(-95, lift: lift)
    fixture.time += .milliseconds(433)
    let companion = makeTestGesture(kind: 16, phase: 1)
    companion.timestamp = lift + 170_000_000
    companion.setIntegerValueField(CGEventField(rawValue: 115)!, value: 2)
    let packet = try #require(NativeGestureSource().capture(companion))
    relay.receive(.gesture(packet), from: peer)
    #expect(fixture.selected == [.previous, .next])
    #expect(fixture.transition.finished == [7, 7])
    #expect(fixture.transition.uncovered.isEmpty && extra == 0)
  }

  @Test func standbyRechecksZoomAndNeverInterruptsAnActiveContact() async {
    let fixture = Fixture()
    fixture.ready = true
    let pages = fixture.pages
    pages.refreshPreview(canReceive: true)
    await pages.checking?.value
    fixture.post(.began, -12)
    await pages.pending?.value
    fixture.time += .seconds(1)
    pages.refreshPreview(canReceive: true)
    #expect(pages.checking == nil && fixture.probes == 1)
    fixture.post(.changed, -90)
    fixture.post(.ended)
    await pages.pending?.value
    #expect(fixture.selected == [.next])
    fixture.pan = true
    pages.refreshPreview(canReceive: true)
    await pages.checking?.value
    #expect(fixture.probes == 2 && fixture.transition.cancellations == 1)
  }

  @Test func movingBetweenSettledTurnsPreservesOnlyOptedInStandby() async {
    for standby in [true, false] {
      let fixture = Fixture()
      fixture.ready = standby
      fixture.pages.refreshPreview(canReceive: true)
      await fixture.pages.checking?.value
      await fixture.turn()
      fixture.time += .milliseconds(350)
      fixture.point.x += 24
      fixture.pages.moved(to: fixture.point)
      #expect(fixture.transition.cancellations == (standby ? 0 : 1))
      await fixture.turn()
      #expect(fixture.selected == [.next, .next])
      #expect(fixture.transition.presented.last?.point == fixture.point)
      fixture.pages.cancel()
    }
  }

  @Test(arguments: [false, true])
  func approachOnlyStagesTheCurrentSpread(_ vertical: Bool) async {
    let fixture = Fixture()
    fixture.ready = true
    func move(_ amount: Int) async {
      fixture.post(.changed, vertical ? 0 : amount, y: vertical ? amount : 0)
      await fixture.pages.pending?.value
    }
    fixture.post(.began)
    await move(-35)
    #expect(fixture.transition.preloads.isEmpty)
    await move(-1)
    await move(-42)
    #expect(fixture.transition.preloads == [fixture.target])
    #expect(fixture.transition.presented.isEmpty && fixture.selected.isEmpty)
    fixture.post(.cancelled)
    await fixture.pages.pending?.value
    #expect(!fixture.transition.staged && fixture.selected.isEmpty)
  }

  @Test(arguments: [false, true])
  func alreadyStagedFrameSurvivesSplitMotionWithoutRestartingCapture(vertical: Bool) async {
    let fixture = Fixture()
    fixture.ready = true
    let pages = fixture.pages
    func change(_ distance: Int) {
      fixture.post(.changed, vertical ? 0 : distance, y: vertical ? distance : 0)
    }
    fixture.post(.began)
    change(-55)
    await pages.pending?.value
    #expect(fixture.transition.staged)
    fixture.time += .milliseconds(160)
    fixture.post(.ended)
    await pages.pending?.value
    #expect(fixture.transition.staged && fixture.selected.isEmpty)
    change(-8)
    change(-11)
    #expect(fixture.transition.staged && fixture.selected.isEmpty)
    var reused = false
    fixture.transition.duringCapture = { reused = fixture.transition.staged }
    change(-6)
    await pages.pending?.value
    #expect(reused && fixture.selected == [.next])
    #expect(fixture.transition.preloads.count == 1)
    #expect(!fixture.transition.staged)
  }

  @Test func unfinishedHoldExpiresOrReleasesOnInterruption() async {
    enum Reason: CaseIterable {
      case cancelled, momentum, next, reversal, moved, paused, focus, timeout
    }
    for reason in Reason.allCases {
      let fixture = Fixture()
      fixture.ready = true
      let pages = fixture.pages
      pages.refreshPreview(canReceive: true)
      await pages.checking?.value
      fixture.post(.began)
      fixture.post(.changed, -55)
      await pages.pending?.value
      fixture.time += .milliseconds(160)
      fixture.post(.ended)
      await pages.pending?.value
      #expect(fixture.transition.staged)
      switch reason {
      case .cancelled: fixture.post(.cancelled)
      case .momentum:
        pages.observe(ScrollPacket(x: -35, y: 0, momentum: 1), at: fixture.point) { _ in
          Issue.record("Momentum turned a spread")
        }
      case .next: fixture.post(.began)
      case .reversal: fixture.post(.changed, 10)
      case .moved: pages.moved(to: .zero)
      case .paused: pages.refreshPreview(canReceive: false)
      case .focus: await fixture.activate(nil)
      case .timeout: await pages.tailExpiry?.value
      }
      #expect(!fixture.transition.staged && fixture.selected.isEmpty)
      pages.cancel()
    }
  }

  @Test(arguments: [152, 199, 200])
  func preparationOverlapsMotionWithoutExtendingRelease(_ afterLift: Int) async {
    let fixture = Fixture()
    fixture.ready = true
    fixture.transition.duringPreload = {
      fixture.time += .milliseconds(60)
      fixture.post(.changed, y: -57)
      fixture.post(.ended)
      fixture.time += .milliseconds(afterLift)
    }
    fixture.post(.began)
    fixture.post(.changed, y: -38)
    await fixture.pages.pending?.value
    #expect(fixture.transition.preloads == [fixture.target])
    #expect(fixture.selected == (afterLift < 200 ? [.next] : []))
    #expect(!fixture.transition.staged)
  }

  @Test func earlyPreparationRequiresBothOptionsAndAFocusedSpread() async {
    for excluded in 0...3 {
      let fixture = Fixture()
      fixture.ready = excluded != 0
      fixture.transition.isEnabled = excluded != 1
      if excluded == 2 { fixture.pid = nil }
      fixture.pan = excluded == 3
      fixture.post(.began)
      fixture.post(.changed, -40)
      await fixture.pages.pending?.value
      #expect(fixture.transition.preloads.isEmpty && fixture.selected.isEmpty)
      fixture.post(.changed, -50)
      fixture.post(.ended)
      await fixture.pages.pending?.value
      #expect(fixture.selected == (fixture.pan ? [] : [.next]))
      #expect(fixture.forwardCount == (fixture.pan ? 4 : 0))
    }
  }

  @Test(arguments: [59, 60])
  func earlyPreparationKeepsFlickDistanceOnLift(_ travel: Int) async {
    let fixture = Fixture()
    fixture.ready = true
    fixture.transition.duringPreload = {
      fixture.time += .milliseconds(67)
      fixture.post(.changed, 38 - travel)
      fixture.post(.ended)
    }
    fixture.post(.began)
    fixture.post(.changed, -38)
    await fixture.pages.pending?.value
    #expect(fixture.transition.preloads == [fixture.target])
    #expect(fixture.selected == (travel == 60 ? [.next] : []))
    #expect(!fixture.transition.staged)
  }

  @Test func changesDuringPreparationRecheckTheLiveContact() async {
    for interruption in 0...4 {
      let fixture = Fixture()
      fixture.ready = true
      fixture.transition.duringPreload = {
        switch interruption {
        case 0: fixture.post(.cancelled)
        case 1: fixture.pages.cancel()
        case 2: fixture.pages.moved(to: .zero)
        case 3:
          fixture.post(.changed, -60)
          fixture.post(.ended)
          fixture.pid = nil
        default:
          fixture.post(.changed, 140)
          fixture.post(.ended)
        }
      }
      fixture.post(.began)
      fixture.post(.changed, -38)
      await fixture.pages.pending?.value
      #expect(fixture.transition.preloads == [fixture.target])
      #expect(fixture.selected == (interruption == 4 ? [.previous] : []))
      #expect(!fixture.transition.staged)
    }
  }

  @Test func pendingLayoutOnlyUsesAReadyWindowAndRechecksTheRoute() async {
    for mode in 0...4 {
      let fixture = Fixture()
      fixture.ready = true
      fixture.delayLayout = true
      let pages = fixture.pages
      pages.refreshPreview(canReceive: true)
      await pages.checking?.value
      fixture.post(.began)
      while fixture.layoutGate == nil { await Task.yield() }
      if mode == 4 { fixture.ready = false }
      fixture.post(.changed, -40)
      for _ in 0..<20 where !fixture.transition.staged { await Task.yield() }
      #expect(fixture.transition.staged == (mode != 4))
      #expect(fixture.selected.isEmpty)
      let work = pages.pending
      if mode == 1 { fixture.pan = true }
      fixture.post(.changed, -50)
      fixture.post(mode == 2 ? .cancelled : .ended)
      if mode == 3 { pages.cancel() }
      fixture.layoutGate?.resume()
      await work?.value
      #expect(fixture.selected == (mode == 0 || mode == 4 ? [.next] : []))
      #expect(!fixture.transition.staged)
      #expect(fixture.forwardCount == (mode == 1 ? 4 : 0))
      #expect(fixture.transition.readyAttempts == (mode == 4 ? 0 : 1))
    }
  }

  @Test(arguments: [false, true])
  func waitingLiftCanStageWhenItReachesTheFront(_ expired: Bool) async {
    let fixture = Fixture()
    fixture.ready = true
    fixture.delayLayout = true
    let pages = fixture.pages
    pages.refreshPreview(canReceive: true)
    await pages.checking?.value

    // Hold the head in its lookup while another complete swipe arrives.
    fixture.post(.began)
    while fixture.layoutGate == nil, pages.pending != nil { await Task.yield() }
    fixture.post(.ended)
    if expired { fixture.time += .milliseconds(200) }
    fixture.post(.began)
    fixture.post(.changed, -95)
    fixture.post(.ended)
    #expect(fixture.transition.readyAttempts == 0)
    let head = fixture.layoutGate
    fixture.layoutGate = nil
    head?.resume()
    while fixture.layoutGate == nil, pages.pending != nil { await Task.yield() }
    for _ in 0..<20 where !fixture.transition.staged { await Task.yield() }
    #expect(fixture.transition.staged)
    #expect(fixture.transition.readyAttempts == 1)
    #expect(fixture.selected.isEmpty)

    // The layout completes too late to start a new capture after lift.
    fixture.time += .milliseconds(102)
    let work = pages.pending
    fixture.layoutGate?.resume()
    await work?.value
    #expect(fixture.transition.frameWaits == [.zero])
    #expect(fixture.selected == [.next])
    #expect(fixture.forwardCount == 0)
  }

  @Test(arguments: [false, true])
  func aBatchedLiftCanStageDuringLayoutWithoutCommittingEarly(_ vertical: Bool) async {
    enum Scenario: CaseIterable {
      case accepted, cancelled, short, late, reserved, disabled, expired
    }
    for scenario in Scenario.allCases {
      let fixture = Fixture()
      fixture.ready = true
      fixture.delayLayout = true
      let pages = fixture.pages
      pages.refreshPreview(canReceive: true)
      await pages.checking?.value
      fixture.post(.began)
      while fixture.layoutGate == nil { await Task.yield() }
      let delta = scenario == .short ? -59 : -95
      fixture.post(.changed, vertical ? 0 : delta, y: vertical ? delta : 0)
      fixture.post(scenario == .cancelled ? .cancelled : .ended)
      if scenario == .late { fixture.time += .milliseconds(145) }
      if scenario == .reserved { fixture.time += .milliseconds(95) }
      if scenario == .disabled { fixture.ready = false }
      for _ in 0..<20 where !fixture.transition.staged { await Task.yield() }
      let staged = scenario == .accepted || scenario == .expired
      #expect(fixture.transition.staged == staged)
      #expect(fixture.selected.isEmpty)
      if scenario == .expired { fixture.time += .milliseconds(200) }
      let work = pages.pending
      fixture.layoutGate?.resume()
      await work?.value
      #expect(
        fixture.selected
          == ([.accepted, .late, .reserved, .disabled].contains(scenario) ? [.next] : []))
      if scenario == .expired { #expect(!fixture.transition.staged) }
      #expect(fixture.transition.readyAttempts == (staged ? 1 : 0))
    }
  }

  @Test(arguments: [false, true])
  func splitThresholdCanStageWhileLayoutIsPending(vertical: Bool) async {
    enum Scenario: CaseIterable {
      case batched, separate, short, pan, reserved, expired
    }
    for scenario in Scenario.allCases {
      let fixture = Fixture()
      fixture.ready = true
      fixture.delayLayout = true
      let pages = fixture.pages
      pages.refreshPreview(canReceive: true)
      await pages.checking?.value
      func move(_ distance: Int) {
        fixture.post(.changed, vertical ? 0 : -distance, y: vertical ? -distance : 0)
      }
      fixture.post(.began)
      while fixture.layoutGate == nil { await Task.yield() }
      move(55)
      fixture.post(.ended)
      if scenario != .batched {
        await Task.yield()
        #expect(!fixture.transition.staged)
      }
      move(8)
      move(11)
      if scenario == .reserved { fixture.time += .milliseconds(95) }
      move(scenario == .short ? 5 : 6)
      for _ in 0..<20 where !fixture.transition.staged { await Task.yield() }
      let eligible = scenario != .short && scenario != .reserved
      #expect(fixture.transition.staged == eligible)
      #expect(fixture.transition.readyAttempts == (eligible ? 1 : 0))
      #expect(fixture.selected.isEmpty)
      if scenario == .pan { fixture.pan = true }
      if scenario == .expired { fixture.time += .milliseconds(200) }
      fixture.layoutGate?.resume()
      await pages.pending?.value
      #expect(!fixture.transition.staged)
      #expect(fixture.forwardCount == (scenario == .pan ? 6 : 0))
      let accepted = [.batched, .separate, .reserved].contains(scenario)
      #expect(fixture.selected == (accepted ? [.next] : []))
    }
  }

  @Test(arguments: [false, true])
  func foregroundLiftCanReuseAnImageWhileLayoutIsPending(vertical: Bool) async {
    enum Scenario: CaseIterable {
      case turn, short, cancelled, disabled, noImage, pan, expired, lostFocus, stopped
    }
    for scenario in Scenario.allCases {
      let fixture = Fixture()
      fixture.ready = true
      fixture.delayLayout = true
      let pages = fixture.pages
      // The early contact has already verified a window. No standby poll ran.
      if scenario != .noImage { fixture.transition.prepare(fixture.target) }
      let prepared = fixture.transition.prepared
      fixture.post(.began)
      while fixture.layoutGate == nil { await Task.yield() }
      fixture.post(.changed, vertical ? 0 : -39, y: vertical ? -39 : 0)
      await Task.yield()
      #expect(fixture.transition.readyAttempts == 0)
      if scenario == .disabled { fixture.ready = false }
      if scenario == .lostFocus { fixture.pid = nil }
      let delta = scenario == .short ? -20 : -41
      fixture.post(
        scenario == .cancelled ? .cancelled : .ended, vertical ? 0 : delta,
        y: vertical ? delta : 0)
      let work = pages.pending
      if scenario == .stopped { pages.cancel() }
      for _ in 0..<20 where !fixture.transition.staged { await Task.yield() }
      let staged = [.turn, .pan, .expired].contains(scenario)
      #expect(fixture.transition.staged == staged)
      #expect(fixture.selected.isEmpty && fixture.transition.presented.isEmpty)
      #expect(fixture.transition.prepared == prepared && fixture.probes == 0)
      fixture.pan = scenario == .pan
      fixture.time += .milliseconds(scenario == .expired ? 200 : 115)
      var reused = false
      fixture.transition.duringCapture = { reused = fixture.transition.staged }
      fixture.layoutGate?.resume()
      await work?.value
      #expect(reused == (scenario == .turn))
      #expect(!fixture.transition.staged)
      #expect(fixture.forwardCount == (scenario == .pan ? 3 : 0))
      let accepted = [.turn, .disabled, .noImage].contains(scenario)
      #expect(fixture.selected == (accepted ? [.next] : []))
      #expect(fixture.transition.prepared == prepared && fixture.probes == 0)
    }
  }

  @Test(arguments: [false, true])
  func delayedFrameCanCoverALiftOnlyWhileTheOriginalProbeIsEligible(vertical: Bool) async {
    enum Scenario: CaseIterable {
      case accepted, pan, expired, reserved, lostFocus, disabled, cancelled, finishedProbe
    }
    for scenario in Scenario.allCases {
      let fixture = Fixture()
      fixture.ready = true
      fixture.delayLayout = true
      let pages = fixture.pages
      let transition = fixture.transition
      transition.prepare(fixture.target)
      transition.awaitingImage = true
      fixture.post(.began)
      while fixture.layoutGate == nil { await Task.yield() }
      fixture.post(.ended, vertical ? 0 : -95, y: vertical ? -95 : 0)
      let work = pages.pending
      for _ in 0..<100 where transition.readyAttempts == 0 { await Task.yield() }
      #expect(transition.readyAttempts == 1 && !transition.staged)
      fixture.time += .milliseconds(scenario == .reserved ? 95 : 25)
      if scenario == .lostFocus { fixture.pid = nil }
      if scenario == .disabled { fixture.ready = false }
      if scenario == .cancelled { pages.cancel() }
      if scenario == .finishedProbe {
        fixture.layoutGate?.resume()
        await work?.value
      }
      transition.awaitingImage = false
      for _ in 0..<30 where !transition.staged {
        try? await Task.sleep(for: .milliseconds(5))
      }
      let eligible = [.accepted, .pan, .expired].contains(scenario)
      #expect(transition.staged == eligible)
      #expect(transition.readyAttempts == (eligible ? 2 : 1))
      #expect(transition.prepared == [fixture.target] && fixture.probes == 0)
      if scenario == .finishedProbe {
        #expect(fixture.selected == [.next])
        continue
      }
      #expect(fixture.selected.isEmpty)
      fixture.pan = scenario == .pan
      fixture.time += .milliseconds(scenario == .expired ? 175 : 90)
      var reused = false
      transition.duringCapture = { reused = transition.staged }
      fixture.layoutGate?.resume()
      await work?.value
      #expect(reused == (scenario == .accepted))
      #expect(!transition.staged)
      #expect(fixture.forwardCount == (scenario == .pan ? 2 : 0))
      let accepted = [.accepted, .reserved, .disabled].contains(scenario)
      #expect(fixture.selected == (accepted ? [.next] : []))
    }
  }

  @Test func batchedLiftPresentsOnceWithoutASecondWindowProbe() async {
    let fixture = Fixture()
    fixture.ready = true
    await fixture.turn()
    #expect(fixture.transition.prepared.isEmpty)
    #expect(fixture.transition.preloads.isEmpty)
    #expect(fixture.transition.presented == [fixture.target])
    #expect(fixture.selected == [.next])
  }

  @Test func missingPermissionKeepsNativeTurn() async {
    let fixture = Fixture()
    fixture.transition.token = nil
    await fixture.turn()
    #expect(fixture.selected == [.next])
    #expect(fixture.transition.presented.count == 1)
    #expect(fixture.transition.finished.isEmpty)
  }

  @Test(arguments: [0, 199, 200, 400])
  func standbyWithoutAFrameKeepsTheReleaseDeadline(_ age: Int) async {
    let fixture = Fixture()
    fixture.ready = true
    fixture.pages.refreshPreview(canReceive: true)
    await fixture.pages.checking?.value
    #expect(fixture.transition.prepared == [fixture.target])
    fixture.transition.token = nil
    fixture.transition.duringCapture = { fixture.time += .milliseconds(age) }
    await fixture.turn()
    #expect(fixture.selected == (age < 200 ? [.next] : []))
    #expect(fixture.transition.presented.count == 1)
    #expect(fixture.transition.finished.isEmpty)
    #expect(fixture.forwardCount == 0)
  }

  @Test func inactiveWindowAndPanDoNotCapture() async {
    let background = Fixture()
    background.pid = nil
    await background.turn()
    #expect(background.selected == [.next])
    #expect(background.transition.prepared.isEmpty && background.transition.presented.isEmpty)
    let zoomed = Fixture()
    zoomed.pan = true
    await zoomed.turn()
    #expect(zoomed.forwardCount == 3)
    #expect(zoomed.transition.prepared.isEmpty && zoomed.transition.presented.isEmpty)
  }

  @Test func recheckAfterCapture() async {
    for interruption in 0...3 {
      let fixture = Fixture()
      fixture.transition.duringCapture = {
        switch interruption {
        case 0: fixture.pid = nil
        case 1: fixture.time += .milliseconds(200)
        case 2: fixture.pages.cancel()
        default: fixture.pages.moved(to: .zero)
        }
      }
      await fixture.turn()
      #expect(fixture.selected.isEmpty)
      #expect(fixture.transition.finished == [7])
      #expect(fixture.transition.cancellations == (interruption >= 2 ? 1 : 0))
    }
  }

  @Test func changeDirectionOrCancelWhileWaitingForImage() async {
    for reverse in [true, false] {
      let fixture = Fixture()
      fixture.transition.duringCapture = {
        if reverse { fixture.post(.changed, 200) } else { fixture.post(.cancelled) }
      }
      fixture.post(.began)
      fixture.post(.changed, -90)
      await fixture.pages.pending?.value
      if reverse {
        fixture.post(.ended)
        await fixture.pages.pending?.value
      }
      #expect(fixture.selected == (reverse ? [.previous] : []))
      #expect(fixture.transition.finished.count == (reverse ? 2 : 1))
    }
  }
}
