import AppKit
import LinkKit
import Testing

@testable import Panel

@Suite struct PreviewSwipeTests {
  private func packet(_ phase: Int64, x: Int = 0, y: Int = 0, momentum: Int64 = 0) -> ScrollPacket {
    ScrollPacket(x: x, y: y, phase: phase, momentum: momentum)
  }

  @Test func coalescingPreservesTheThresholdAndTurnsOnlyOnRelease() {
    for deltas in [[-80], [-10, -30, -40]] {
      var swipe = PreviewSwipe()
      #expect(swipe.update(packet(128)) == nil)
      #expect(swipe.update(packet(1)) == nil)
      for x in deltas {
        #expect(swipe.update(packet(2, x: x, y: 1)) == nil)
      }
      #expect(swipe.update(packet(4)) == .next)
      #expect(swipe.update(packet(4)) == nil)
    }
  }

  @Test func momentumCannotRepeatATurnOrBlockTheNextSwipe() {
    var swipe = PreviewSwipe()
    let start = ContinuousClock.now
    #expect(swipe.update(packet(1, x: -100), now: start) == nil)
    #expect(swipe.update(packet(4), now: start) == .next)
    for phase: Int64 in [1, 2, 3] {
      #expect(swipe.update(packet(0, x: -120, momentum: phase), now: start) == nil)
    }
    let next = start + .milliseconds(40)
    #expect(swipe.update(packet(1), now: next) == nil)
    #expect(swipe.update(packet(2, x: 120), now: next) == nil)
    #expect(swipe.update(packet(4), now: next) == .previous)
  }

  @Test func jitterReversalAndNonHorizontalMovementStayScrolls() {
    for movement in [
      [packet(2, x: 59)], [packet(2, x: -150), packet(2, x: 140)],
      [packet(2, x: 100, y: -200)], [packet(2, x: -120, y: 120)],
    ] {
      var swipe = PreviewSwipe()
      for event in [packet(1)] + movement + [packet(4)] {
        #expect(swipe.update(event) == nil)
      }
    }
  }

  @Test func wheelsMissingStartsAndCancellationsCannotTurn() {
    var swipe = PreviewSwipe()
    for event in [
      packet(0, x: 120), packet(128), packet(2, x: 120), packet(4),
      packet(1), packet(2, x: -120), packet(8), packet(4),
    ] {
      #expect(swipe.update(event) == nil)
    }
  }

  @Test func shortFlickNeedsSpeedAndDirection() {
    let start = ContinuousClock.now
    for (x, ms, expected): (Int, Int, PreviewSwipe.Direction?) in [
      (-72, 75, .next), (72, 75, .previous), (-72, 230, nil), (39, 20, nil),
    ] {
      var swipe = PreviewSwipe()
      _ = swipe.update(packet(1, x: x), now: start)
      #expect(swipe.update(packet(4), now: start + .milliseconds(ms)) == expected)
    }
  }

  @Test func shortFlickUsesContactTimeAcrossDelayedAndBatchedReads() {
    let now = ContinuousClock.now
    let tick: UInt64 = 9_007_199_254_740_993
    for vertical in [false, true] {
      for (end, delivery, turns): (UInt64, Int, Bool) in [
        (tick + 42_000_000, 290, true), (tick + 140_000_000, 290, true),
        (tick + 140_000_001, 12, false), (tick - 1, 12, false),
        (UInt64.max, 12, false),
      ] {
        var swipe = PreviewSwipe()
        let begin = packet(1, x: vertical ? 0 : -63, y: vertical ? -63 : 0)
        _ = swipe.update(begin.recordingContactTime(at: tick), now: now)
        let result = swipe.update(
          packet(4).recordingContactTime(at: end), now: now + .milliseconds(delivery),
          verticalPaging: vertical, trackingSpread: true)
        #expect(result == (turns ? .next : nil))
      }
    }
  }

  @Test func staleReleaseCannotCompleteASwipe() {
    var swipe = PreviewSwipe()
    let start = ContinuousClock.now
    #expect(swipe.update(packet(1), now: start) == nil)
    #expect(swipe.update(packet(2, x: 120), now: start) == nil)
    #expect(swipe.update(packet(4), now: start + .seconds(2)) == nil)
  }

  @Test func aCommittedSwipeOnlyResolvesItsOwnNeighbor() {
    let forward = PreviewPage.spreadTargets(visible: 21..<23, count: 28, committed: .next)
    let reverse = PreviewPage.spreadTargets(visible: 23..<25, count: 28, committed: .previous)
    let tracking = PreviewPage.spreadTargets(visible: 21..<23, count: 28)
    #expect(forward.previous == nil && forward.next == 24)
    #expect(reverse.previous == 21 && reverse.next == nil)
    #expect(tracking.previous == 19 && tracking.next == 24)
    let cover = PreviewPage.spreadTargets(visible: 0..<1, count: 28, committed: .previous)
    let last = PreviewPage.spreadTargets(visible: 27..<28, count: 28, committed: .next)
    #expect(cover.previous == nil && cover.next == nil)
    #expect(last.previous == nil && last.next == nil)
  }

  @Test func spreadDocumentRequiresTheFocusedOwnerAndValidGeometry() throws {
    let window = AXUIElementCreateApplication(getpid())
    let scroll = AXUIElementCreateSystemWide()
    var origin = CGPoint(x: 10, y: -240)
    var size = CGSize(width: 720, height: 510)
    let point = try #require(AXValueCreate(.cgPoint, &origin))
    let dimensions = try #require(AXValueCreate(.cgSize, &size))
    let attrs = [window, scroll, point, dimensions] as CFArray
    let current = try #require(PreviewPage.SpreadDocument(attrs, window: window))
    #expect(CFEqual(current.scroll, scroll))
    #expect(current.bounds == CGRect(origin: origin, size: size))
    #expect(PreviewPage.SpreadDocument(attrs, window: scroll) == nil)
    for fields in [
      [window, scroll, point], [window, point, point, dimensions],
      [window, scroll, dimensions, point], [point, scroll, point, dimensions],
    ] as [[CFTypeRef]] {
      #expect(PreviewPage.SpreadDocument(fields as CFArray, window: window) == nil)
    }
  }

  @Test func viewportRequiresTheScrollAreaAndBothGeometryValues() throws {
    var origin = CGPoint(x: -340, y: 90)
    var size = CGSize(width: 800, height: 500)
    let point = try #require(AXValueCreate(.cgPoint, &origin))
    let dimensions = try #require(AXValueCreate(.cgSize, &size))
    let viewport = PreviewPage.viewport(from: [kAXScrollAreaRole, point, dimensions] as CFArray)
    #expect(viewport == CGRect(origin: origin, size: size))
    #expect(PreviewPage.viewport(from: nil) == nil)
    #expect(PreviewPage.viewport(from: [kAXScrollAreaRole, point] as CFArray) == nil)
    #expect(PreviewPage.viewport(from: ["AXGroup", point, dimensions] as CFArray) == nil)
    #expect(PreviewPage.viewport(from: [kAXScrollAreaRole, dimensions, point] as CFArray) == nil)
    #expect(PreviewPage.viewport(from: [kAXScrollAreaRole, point, NSNull()] as CFArray) == nil)
  }

  @Test func spreadTargetsTheFarPageWithoutSkippingASpread() {
    let targets = PreviewPage.spreadTargets(visible: 25..<27, count: 267)
    #expect(targets.previous == 23)
    #expect(targets.next == 28)
    #expect(PreviewPage.spreadTargets(visible: 27..<29, count: 267).previous == 25)
  }

  @Test func pairedTurnRequiresBothPagesInOneRead() throws {
    let left = AXUIElementCreateApplication(getpid())
    let right = AXUIElementCreateSystemWide()
    for far in [3, 4] {
      let selected = 7 - far
      let target = try #require(
        PreviewPage.SpreadTarget.adjacent(far: far, selected: selected) { start, length in
          #expect(start == 3)
          #expect(length == 2)
          return [left, right]
        })
      #expect(CFEqual(target.page, far == 3 ? left : right))
      let partner = try #require(target.counter)
      #expect(CFEqual(partner, far == 3 ? right : left))
      for incomplete in [[], [left], [right], [left, left]] {
        let missing = PreviewPage.SpreadTarget.adjacent(far: far, selected: selected) { _, _ in
          incomplete
        }
        #expect(missing == nil)
      }
    }
    let alone = try #require(
      PreviewPage.SpreadTarget.adjacent(far: 0, selected: 0) { start, length in
        #expect(start == 0)
        #expect(length == 1)
        return [left]
      })
    #expect(CFEqual(alone.page, left))
    #expect(alone.counter == nil)
  }

  @Test func counterRequiresTheCompleteVisibleDestinationInEitherOrder() throws {
    let page = AXUIElementCreateApplication(getpid())
    let counter = AXUIElementCreateSystemWide()
    let other = AXUIElementCreateApplication(1)
    let destination = PreviewPage.SpreadTarget(page: page, counter: counter)
    for pair in [[page, counter], [counter, page]] {
      let visible = try #require(destination.visibleCounter(in: pair))
      #expect(CFEqual(visible, counter))
    }
    for pair in [
      [], [counter], [page, page], [counter, other], [page, other], [page, counter, other],
    ] {
      #expect(destination.visibleCounter(in: pair) == nil)
    }
    let single = PreviewPage.SpreadTarget(page: page, counter: nil)
    #expect(single.visibleCounter(in: [page, counter]) == nil)
    let duplicate = PreviewPage.SpreadTarget(page: page, counter: page)
    #expect(duplicate.visibleCounter(in: [page, page]) == nil)
  }

  @Test func batchedGeometryRejectsMissingOrInvalidValues() throws {
    var origin = CGPoint(x: -512, y: 14)
    var size = CGSize(width: 640, height: 480)
    let point = try #require(AXValueCreate(.cgPoint, &origin))
    let dimensions = try #require(AXValueCreate(.cgSize, &size))
    #expect(
      PreviewPage.frame(from: [point, dimensions] as CFArray) == CGRect(origin: origin, size: size))
    #expect(PreviewPage.frame(from: nil) == nil)
    #expect(PreviewPage.frame(from: [point] as CFArray) == nil)
    #expect(PreviewPage.frame(from: [dimensions, point] as CFArray) == nil)
    #expect(PreviewPage.frame(from: [point, NSNull()] as CFArray) == nil)
    var error = AXError.noValue
    let missing = try #require(AXValueCreate(.axError, &error))
    #expect(PreviewPage.frame(from: [missing, dimensions] as CFArray) == nil)
    origin.x = .infinity
    let invalid = try #require(AXValueCreate(.cgPoint, &origin))
    #expect(PreviewPage.frame(from: [invalid, dimensions] as CFArray) == nil)
    size.height = 0
    let empty = try #require(AXValueCreate(.cgSize, &size))
    #expect(PreviewPage.frame(from: [point, empty] as CFArray) == nil)
  }

  @Test func reversalPaintsTheFarPageThenRestoresTheOriginalSelection() {
    for side in [PreviewSwipe.Direction.next, .previous] {
      let first = PreviewPage.restoration(from: side, selectedOffset: 0, count: 2)
      let second = PreviewPage.restoration(from: side, selectedOffset: 1, count: 2)
      #expect(first.page == (side == .next ? 0 : 1))
      #expect(second.page == first.page)
      #expect(first.counter == (side == .next ? nil : 0))
      #expect(second.counter == (side == .next ? 1 : nil))
      let alone = PreviewPage.restoration(from: side, selectedOffset: 0, count: 1)
      #expect(alone.page == 0)
      #expect(alone.counter == nil)
    }
  }

  @Test func onlyAnEmptyGroupOwnedByTheTargetPageCanSelectItsCounter() {
    let page = AXUIElementCreateApplication(getpid())
    func matches(_ size: CGSize, parent: AXUIElement, role: String = kAXGroupRole) -> Bool {
      var size = size
      guard let value = AXValueCreate(.cgSize, &size) else { return false }
      return PreviewPage.isCounterGroup([role, parent, value] as CFArray, in: page)
    }

    #expect(matches(.zero, parent: page))
    #expect(!matches(CGSize(width: 224, height: 440), parent: page))
    #expect(!matches(.zero, parent: AXUIElementCreateSystemWide()))
    #expect(!matches(.zero, parent: page, role: kAXStaticTextRole))
    #expect(!PreviewPage.isCounterGroup(nil, in: page))
    #expect(!PreviewPage.isCounterGroup([kAXGroupRole, page, NSNull()] as CFArray, in: page))
  }

  @Test func counterFollowsTheSelectedPageInBothDirections() {
    for selected in [25, 26] {
      let next = PreviewPage.counterIndex(from: selected, toward: .next, count: 267)
      #expect(next == selected + 2)
      #expect(PreviewPage.counterIndex(from: next, toward: .previous, count: 267) == selected)
    }
    #expect(PreviewPage.counterIndex(from: 0, toward: .next, count: 68) == 2)
    #expect(PreviewPage.counterIndex(from: 1, toward: .previous, count: 68) == 0)
    #expect(PreviewPage.counterIndex(from: 66, toward: .next, count: 68) == 67)
    #expect(PreviewPage.counterIndex(from: 67, toward: .previous, count: 68) == 65)
  }

  @Test func counterUsesPreviewLabelsAndIgnoresEarlierFilenameMatches() {
    let offset = PreviewPage.selectedOffset
    #expect(offset("Page 27.pdf – Page 26 of 267", "Page 26", "Page 27", 267) == 0)
    #expect(offset("Page 26.pdf – Page 27 of 267", "Page 26", "Page 27", 267) == 1)
    #expect(offset("Dokument.pdf – Seite 7 von 68", "Seite 6", "Seite 7", 68) == 1)
    #expect(offset("Source.pdf – Page iii", "Page ii", "Page iii", 28) == 1)
    #expect(offset("Source.pdf", "", "", 28) == nil)
    #expect(offset("Source.pdf", "Page 8", "Page 9", 28) == nil)
  }

  @Test func pageNumberInFileNameCannotSelectAPageWhilePreviewIsUpdating() {
    let offset = PreviewPage.selectedOffset
    #expect(offset("Book.pdf – Page 30 of 68", "Page 2", "Page 3", 68) == nil)
    #expect(offset("Book.pdf – Page 3 of 68", "Page 2", "Page 3", 68) == 1)
    #expect(offset("Page 21.pdf – Page 18 of 28", "Page 20", "Page 21", 28) == nil)
    #expect(offset("Page 21.pdf – Page 21 of 28", "Page 20", "Page 21", 28) == 1)
    #expect(offset("Seite 7 – Seite 7.pdf – Seite 4 von 68", "Seite 6", "Seite 7", 68) == nil)
  }

  @Test func counterSeparatesTheSelectedPageFromTheLocalizedTotal() {
    let offset = PreviewPage.selectedOffset
    #expect(offset("Page 24 of 28", "Page 24", "Page 25", 28) == 0)
    #expect(offset("Book.pdf – 24/25페이지", "24페이지", "25페이지", 25) == 0)
    #expect(offset("Book.pdf – 25/25페이지", "24페이지", "25페이지", 25) == 1)
    #expect(offset("Book.pdf – 22/25페이지", "24페이지", "25페이지", 25) == nil)
    #expect(offset("Book.pdf – 24 / 28 ページ", "24ページ", "25ページ", 28) == 0)
    #expect(offset("Book.pdf – 页码：25/28", "第24页", "第25页", 28) == 1)
    #expect(offset("Book.pdf – 頁面24/28", "第24頁", "第25頁", 28) == 0)
    #expect(offset("Book.pdf – Sida 24 av 28", "Sidan 24", "Sidan 25", 28) == 0)
    #expect(offset("Book.pdf – Page 25 sur 28", "Page\u{a0}24", "Page\u{a0}25", 28) == 1)
    #expect(offset("Book.pdf – ٢٤/٢٥", "24", "25", 25) == 0)
    #expect(offset("Book.pdf – 25 of 25", "24", "25", 25) == 1)
  }

  @Test func changingDocumentOrAmbiguousCounterCannotChooseASide() {
    let offset = PreviewPage.selectedOffset
    #expect(offset("Book – Page 25.pdf", "Page 24", "Page 25", 28) == nil)
    #expect(offset("Book.pdf – 24/25페이지", "24페이지", "25페이지", 28) == nil)
    #expect(offset("Book.pdf – Page 24 of 88", "Page 24", "Page 25", 28) == nil)
    #expect(offset("Book.pdf – Page 24 and Page 25", "Page 24", "Page 25", 25) == nil)
    #expect(offset("Book.pdf – 24/25", "A24B", "AB25", 25) == nil)
    #expect(offset("Book.pdf – 24/25", "Page 24", "Seite 25", 25) == nil)
  }

  @Test func staleCounterNeverChoosesASideBeforeTheNewSelectionArrives() throws {
    let offset = PreviewPage.selectedOffset
    #expect(offset("Page 25.pdf", "Page 24", "Page 25", 28) == nil)
    #expect(offset("Scan.pdf – Page 22 of 28", "Page 24", "Page 25", 28) == nil)
    #expect(offset("Book.pdf – Page iii", "Page i", "Page ii", 28) == nil)
    #expect(offset("Book.pdf – 22 of 28", "2", "3", 28) == nil)
    #expect(offset("Book.pdf – Page 24 and Page 25", "Page 24", "Page 25", 28) == nil)
    #expect(offset("Book.pdf – Page 24", "Page 24", "Page 24", 28) == nil)
    for selected in [24, 25] {
      let side = try #require(offset("Scan.pdf – Page \(selected) of 28", "Page 24", "Page 25", 28))
      let index = (24 - 1) + side
      #expect(index + 1 == selected)
      #expect(PreviewPage.counterIndex(from: index, toward: .next, count: 28) + 1 == selected + 2)
      #expect(
        PreviewPage.counterIndex(from: index, toward: .previous, count: 28) + 1 == selected - 2)
    }
  }

  @Test func recheckingATitleRequiresBothOriginalPagesInOrder() {
    let left = AXUIElementCreateApplication(getpid())
    let right = AXUIElementCreateSystemWide()
    let other = AXUIElementCreateApplication(1)
    let pages = [left, right]
    #expect(PreviewPage.samePages(pages, pages))
    #expect(!PreviewPage.samePages(pages, [right, left]))
    #expect(!PreviewPage.samePages(pages, [left, other]))
    #expect(!PreviewPage.samePages(pages, [left]))
    #expect(!PreviewPage.samePages(pages, [left, left]))
    #expect(!PreviewPage.samePages([], []))
  }

  @Test func spreadRequiresTheRequestedPageAtEachIndex() {
    let matches = PreviewPage.matchesPage
    #expect(matches(["AXPage", 19] as CFArray, 19))
    #expect(!matches(["AXPage", 17] as CFArray, 19))
    #expect(!matches(["AXGroup", 19] as CFArray, 19))
    #expect(!matches(["AXPage", NSNull()] as CFArray, 19))
    #expect(!matches(["AXPage"] as CFArray, 19))
    #expect(!matches(nil, 19))
  }

  @Test func spreadReadsPositionSizeIndexAndLocalizedLabelTogether() throws {
    var point = CGPoint(x: -124, y: 80)
    var size = CGSize(width: 250, height: 350)
    let origin = try #require(AXValueCreate(.cgPoint, &point))
    let dimensions = try #require(AXValueCreate(.cgSize, &size))
    let title = NSAttributedString(string: "Seite 21")
    let page = try #require(
      PreviewPage.SpreadPage(["AXPage", 20, origin, dimensions, title] as CFArray))
    #expect(page.index == 20)
    #expect(page.frame == CGRect(origin: point, size: size))
    #expect(page.label == "Seite 21")
    let plain = PreviewPage.SpreadPage(["AXPage", 19, origin, dimensions, "Page 20"] as CFArray)
    #expect(plain?.label == "Page 20")
    let unlabeled = PreviewPage.SpreadPage(["AXPage", 19, origin, dimensions, NSNull()] as CFArray)
    #expect(unlabeled?.label == "")
    #expect(PreviewPage.SpreadPage(["AXPage", 20, origin, NSNull(), title] as CFArray) == nil)
    #expect(PreviewPage.SpreadPage(["AXGroup", 20, origin, dimensions, title] as CFArray) == nil)
    #expect(PreviewPage.SpreadPage(["AXPage", -1, origin, dimensions, title] as CFArray) == nil)
    #expect(PreviewPage.SpreadPage(nil) == nil)
  }

  @Test func spreadTargetsRespectCoverAndUnpairedLastPage() {
    let cover = PreviewPage.spreadTargets(visible: 0..<1, count: 6)
    #expect(cover.previous == nil)
    #expect(cover.next == 2)
    let firstPair = PreviewPage.spreadTargets(visible: 1..<3, count: 6)
    #expect(firstPair.previous == 0)
    #expect(firstPair.next == 4)
    let lastPair = PreviewPage.spreadTargets(visible: 3..<5, count: 6)
    #expect(lastPair.previous == 1)
    #expect(lastPair.next == 5)
    let lastPage = PreviewPage.spreadTargets(visible: 5..<6, count: 6)
    #expect(lastPage.previous == 3)
    #expect(lastPage.next == nil)
    #expect(PreviewPage.spreadTargets(visible: 3..<5, count: 5).next == nil)
  }

  @Test func horizontalFitAllowsOnePointOfRoundingAndVerticalOverflow() {
    let viewport = CGRect(x: 100, y: 50, width: 600, height: 400)
    let point = CGPoint(x: 300, y: 200)
    func fits(_ width: CGFloat, x: CGFloat = 100) -> Bool {
      let document = CGRect(x: x, y: 0, width: width, height: 900)
      return PreviewPage.fits(document: document, viewport: viewport, at: point)
    }
    #expect(fits(600))
    #expect(fits(601))
    #expect(!fits(601.5))
    #expect(!fits(602, x: 99))
    #expect(!fits(900))
    #expect(!fits(900, x: -200))
  }

  @Test func elasticOffsetDoesNotTurnAFittedPageIntoAPan() {
    let viewport = CGRect(x: 200, y: 100, width: 834, height: 500)
    for dx: CGFloat in [-227, 227] {
      let shifted = viewport.offsetBy(dx: dx, dy: 0)
      for x: CGFloat in [215, 610, 1020] {
        let point = CGPoint(x: x, y: 225)
        #expect(PreviewPage.fits(document: shifted, viewport: viewport, at: point))
        let zoomed = shifted.insetBy(dx: -160, dy: 0)
        #expect(!PreviewPage.fits(document: zoomed, viewport: viewport, at: point))
      }
    }
  }

  @Test func pointerMustBeInsideBothDocumentAndViewport() {
    let viewport = CGRect(x: 100, y: 50, width: 600, height: 400)
    let document = CGRect(x: 150, y: 0, width: 500, height: 900)
    let point = CGPoint(x: 300, y: 200)
    #expect(PreviewPage.fits(document: document, viewport: viewport, at: point))
    #expect(!PreviewPage.fits(document: .zero, viewport: viewport, at: point))
    #expect(!PreviewPage.fits(document: document, viewport: .zero, at: point))
    for outside in [CGPoint(x: 120, y: 200), CGPoint(x: 300, y: 500)] {
      #expect(!PreviewPage.fits(document: document, viewport: viewport, at: outside))
    }
  }
}

@Suite @MainActor struct PreviewSwipeDeliveryTests {
  private let point = CGPoint(x: 150, y: 67)
  private let start = ContinuousClock.now

  @Test func twoSwipesInOneBatchDeliverOrderedNativeEventsWithoutRawScroll() async throws {
    var swipes = [CGEvent]()
    var scrolls = [CGEvent]()
    let pages = PreviewPageTurn(
      now: { start }, active: { 12 }, previewAt: { _ in 12 }, navigation: { _, _ in .page })
    let gestures = NativeGestureReceiver(pages: pages, deliver: { swipes.append($0) })
    let pointer = RemotePointer(
      gestures: gestures, bounds: { CGRect(x: 0, y: 0, width: 400, height: 301) },
      post: { scrolls.append($0) })
    pointer.enter(at: 0.5, from: .full)
    scrolls.removeAll()
    for x in [-100, 100] {
      pointer.scroll(ScrollPacket(x: 0, y: 0, phase: 1))
      pointer.scroll(ScrollPacket(x: x, y: 0, phase: 2))
      pointer.scroll(ScrollPacket(x: 0, y: 0, phase: 4))
      pointer.scroll(ScrollPacket(x: x, y: 0, momentum: 1))
      pointer.scroll(ScrollPacket(x: 0, y: 0, momentum: 3))
    }
    #expect(swipes.isEmpty)
    await pages.pending?.value
    #expect(scrolls.isEmpty)
    #expect(swipes.count == 2)
    #expect(swipes.allSatisfy { $0.location == CGPoint(x: 12, y: 150) && $0.flags.isEmpty })
    let events = swipes.compactMap { NSEvent(cgEvent: $0) }
    #expect(events.allSatisfy { $0.type == .swipe && $0.deltaX == 0 })
    #expect(events.map { $0.deltaY } == [-1, 1])
  }

  private func nativeSwipe(_ direction: Int64, at timestamp: CGEventTimestamp? = nil) throws
    -> NativeGesture
  {
    let event = makeTestGesture(kind: 16, phase: 1)
    if let timestamp { event.timestamp = timestamp }
    event.setIntegerValueField(CGEventField(rawValue: 115)!, value: direction)
    return try #require(NativeGestureSource().capture(event))
  }

  @Test(arguments: [true, false])
  func fittedPageTurnsOnceOnEitherAxisWithoutBounce(vertical: Bool) async throws {
    for (delta, ms) in [(-80, 180), (80, 180), (-60, 90), (60, 90)] {
      var time = start
      var swipes = [CGEvent]()
      let pages = PreviewPageTurn(
        now: { time }, active: { 12 }, previewAt: { _ in 12 }, navigation: { _, _ in .fittedPage })
      let receiver = NativeGestureReceiver(
        pages: pages, isPreview: { true }, deliver: { swipes.append($0) })
      let paired = try nativeSwipe(vertical ? (delta < 0 ? 2 : 1) : (delta < 0 ? 4 : 8))
      func scroll(_ amount: Int, phase: Int64 = 0, momentum: Int64 = 0) {
        let packet = ScrollPacket(
          x: vertical ? 0 : amount, y: vertical ? amount : 0, phase: phase, momentum: momentum)
        receiver.scroll(packet, at: point) { _ in Issue.record("Fitted page received a raw scroll")
        }
      }
      scroll(0, phase: 1)
      await pages.pending?.value
      scroll(delta / 2, phase: 2)
      scroll(delta / 2, phase: 2)
      await pages.pending?.value
      receiver.receive(paired, at: point)
      #expect(swipes.isEmpty)
      time += .milliseconds(ms)
      scroll(0, phase: 4)
      await pages.pending?.value
      scroll(delta, momentum: 1)
      scroll(delta, momentum: 2)
      scroll(0, momentum: 3)
      receiver.receive(paired, at: point)
      await pages.pending?.value
      #expect(swipes.count == 1)
      let event = try #require(swipes.first.flatMap { NSEvent(cgEvent: $0) })
      #expect(event.type == .swipe && event.deltaX == 0)
      #expect(event.deltaY == (delta < 0 ? -1 : 1))
    }
  }

  @Test func fittedPageRejectsDriftDiagonalAndCancelledSwipes() async {
    for (x, y, end, ms): (Int, Int, Int64, Int) in [
      (0, 3, 4, 30), (0, -59, 4, 90), (0, 79, 4, 180), (100, -100, 4, 90), (0, -120, 8, 90),
    ] {
      var time = start
      let pages = PreviewPageTurn(
        now: { time }, active: { 12 }, previewAt: { _ in 12 }, navigation: { _, _ in .fittedPage })
      let receiver = NativeGestureReceiver(
        pages: pages, deliver: { _ in Issue.record("Unexpected page turn") })
      for packet in [
        ScrollPacket(x: 0, y: 0, phase: 1), ScrollPacket(x: x, y: y, phase: 2),
        ScrollPacket(x: 0, y: 0, phase: end),
      ] {
        if packet.phase == end { time += .milliseconds(ms) }
        receiver.scroll(packet, at: point) { _ in Issue.record("Unscrollable page bounced") }
      }
      await pages.pending?.value
    }
  }

  @MainActor private final class Spread {
    var time = ContinuousClock.now
    var selections = [PreviewSwipe.Direction?]()
    var available = true
    var owner: pid_t? = 12
    var duringShow: ((Spread) -> Void)?

    lazy var pages = PreviewPageTurn(
      now: { [weak self] in self?.time ?? .now }, active: { [weak self] in self?.owner },
      previewAt: { _ in 12 },
      navigation: { [weak self] _, _ in
        .spread { [weak self] direction, _ in
          guard let self else { return false }
          self.selections.append(direction)
          let action = self.duringShow
          self.duringShow = nil
          action?(self)
          return self.available
        }
      })

    func scroll(_ delta: Int, vertical: Bool = false, phase: Int64 = 0, momentum: Int64 = 0) {
      let packet = ScrollPacket(
        x: vertical ? 0 : delta, y: vertical ? delta : 0, phase: phase, momentum: momentum)
      pages.observe(
        packet, at: CGPoint(x: 150, y: 67),
        forward: { _ in Issue.record("Fitted spread received a raw scroll") },
        turn: { _ in Issue.record("Spread also received a discrete turn") })
    }
  }

  @Test(arguments: [-1, 1])
  func wirelessBendsKeepTheSameSpreadDecisionAcrossReads(_ sign: Int) async throws {
    func change(_ x: Int, _ y: Int, _ phase: Int64 = 2) -> Message {
      .scroll(ScrollPacket(x: x * sign, y: y * sign, phase: phase))
    }
    let begin = change(0, 0, 1)
    let end = change(0, 0, 4)
    let turn: [PreviewSwipe.Direction?] = [sign < 0 ? .next : .previous]
    let cases: [([Message], [PreviewSwipe.Direction?])] = [
      ([begin, change(11, 1), change(1, 95), end], []),
      ([change(0, 7, 1), change(8, 0), change(90, 0), end], []),
      ([begin, change(8, 1), change(1, 9), change(100, 0), end], turn),
      ([begin, change(1, 8), change(22, 1), change(0, 121), end], turn),
    ]
    for (contact, expected) in cases {
      let messages =
        contact + [
          .scroll(ScrollPacket(x: 0, y: 13 * sign, momentum: 1)),
          .scroll(ScrollPacket(x: 0, y: 7 * sign, momentum: 2)),
          .scroll(ScrollPacket(x: 0, y: 0, momentum: 3)),
        ]
      for cut in 0...contact.count {
        let spread = Spread()
        var reader = FrameBuffer()
        for batch in [messages.prefix(cut), messages.dropFirst(cut)] {
          var bytes = Data()
          for message in batch {
            bytes.append(try JSONEncoder().encode(message))
            bytes.append(10)
          }
          for case .scroll(let packet) in try reader.receive(bytes, coalescingScroll: true) {
            spread.pages.observe(
              packet, at: point, forward: { _ in Issue.record("Unexpected pan") },
              turn: { _ in Issue.record("Unexpected discrete swipe") })
          }
          await spread.pages.pending?.value
        }
        #expect(spread.selections == expected)
      }
    }
  }

  @Test(arguments: [true, false])
  func liftDuringSpreadWriteUsesTheSameThresholdAsAfterIt(vertical: Bool) async {
    for sign in [-1, 1] {
      for remaining in [35, 36, 50] {
        let spread = Spread()
        spread.duringShow = { current in
          current.scroll(sign * (remaining - 100), vertical: vertical, phase: 2)
          current.scroll(0, phase: 4)
        }
        spread.scroll(sign * 100, vertical: vertical, phase: 1)
        await spread.pages.pending?.value
        let target: PreviewSwipe.Direction = sign < 0 ? .next : .previous
        let expected: [PreviewSwipe.Direction?] = remaining >= 36 ? [target] : [target, nil]
        #expect(spread.selections == expected)
      }
    }
  }

  @Test(arguments: [true, false])
  func newContactWithoutALiftKeepsTheLastSpread(duringWrite: Bool) async {
    let spread = Spread()
    if duringWrite { spread.duringShow = { $0.scroll(0, phase: 1) } }
    spread.scroll(-100, phase: 1)
    await spread.pages.pending?.value
    if !duringWrite { spread.scroll(0, phase: 1) }
    spread.scroll(100, phase: 2)
    spread.scroll(0, phase: 4)
    await spread.pages.pending?.value
    #expect(spread.selections == [.next, .previous])
  }

  @Test func liftDuringUndoCannotReviveThePreviousTarget() async {
    let spread = Spread()
    spread.scroll(-100, phase: 1)
    await spread.pages.pending?.value
    spread.duringShow = { current in
      current.scroll(-30, phase: 2)
      current.scroll(0, phase: 4)
    }
    spread.scroll(80, phase: 2)
    await spread.pages.pending?.value
    #expect(spread.selections == [.next, nil])
  }

  @Test func failedSpreadWriteDoesNotUndoAnUnconfirmedSelection() async {
    let spread = Spread()
    spread.available = false
    spread.duringShow = { current in
      current.scroll(0, phase: 8)
    }
    spread.scroll(-100, phase: 1)
    await spread.pages.pending?.value
    #expect(spread.selections == [.next])
  }

  @Test(arguments: [true, false])
  func slowSpreadWriteHonorsAnInterveningCancellationOrRetreat(cancelled: Bool) async {
    let spread = Spread()
    spread.duringShow = { current in
      if !cancelled { current.scroll(80, phase: 2) }
      current.scroll(0, phase: cancelled ? 8 : 4)
      current.time += .milliseconds(201)
    }
    spread.scroll(-100, phase: 1)
    await spread.pages.pending?.value
    #expect(spread.selections == [.next, nil])
  }

  @Test func slowSpreadWriteCannotStartALateTurnOrRestoreAfterLosingOwnership() async {
    for interrupt: (Spread) -> Void in [
      { $0.owner = nil },
      { $0.pages.moved(to: .zero) },
      { $0.scroll(0, phase: 1) },
      { $0.time += .milliseconds(249) },
    ] {
      let spread = Spread()
      spread.duringShow = { current in
        current.scroll(0, phase: 8)
        current.time += .milliseconds(201)
        interrupt(current)
      }
      spread.scroll(-100, phase: 1)
      await spread.pages.pending?.value
      #expect(spread.selections == [.next])
    }

    let spread = Spread()
    spread.duringShow = { current in
      current.scroll(200, phase: 2)
      current.scroll(0, phase: 4)
      current.time += .milliseconds(201)
    }
    spread.scroll(-100, phase: 1)
    await spread.pages.pending?.value
    #expect(spread.selections == [.next])
  }

  @Test(arguments: [true, false])
  func spreadChangesDuringDragAndDoesNotTurnAgainOnLift(vertical: Bool) async {
    for delta in [-100, 100] {
      let spread = Spread()
      let expected: [PreviewSwipe.Direction?] = [delta < 0 ? .next : .previous]
      spread.scroll(0, phase: 1)
      spread.scroll(delta, vertical: vertical, phase: 2)
      await spread.pages.pending?.value
      #expect(spread.selections == expected)
      spread.scroll(0, phase: 4)
      await spread.pages.pending?.value
      spread.scroll(delta, vertical: vertical, momentum: 1)
      spread.scroll(delta, vertical: vertical, momentum: 2)
      spread.scroll(0, momentum: 3)
      await spread.pages.pending?.value
      #expect(spread.selections == expected)
    }
  }

  @Test(arguments: [true, false])
  func spreadRestoresOriginalOnReversalOrCancellation(cancelled: Bool) async {
    let spread = Spread()
    spread.scroll(-100, phase: 1)
    await spread.pages.pending?.value
    #expect(spread.selections == [.next])
    if !cancelled {
      spread.scroll(80, phase: 2)
      await spread.pages.pending?.value
      #expect(spread.selections == [.next, nil])
    }
    spread.scroll(0, phase: cancelled ? 8 : 4)
    await spread.pages.pending?.value
    #expect(spread.selections == [.next, nil])
  }

  @Test(arguments: [0, 30, 200])
  func heldSpreadDoesNotSnapBackOnLift(reversal: Int) async {
    let spread = Spread()
    spread.scroll(-100, phase: 1)
    await spread.pages.pending?.value
    spread.scroll(reversal, phase: 2)
    await spread.pages.pending?.value
    let expected: [PreviewSwipe.Direction?] = reversal == 200 ? [.next, .previous] : [.next]
    #expect(spread.selections == expected)
    spread.time += .seconds(2)
    spread.scroll(0, phase: 4)
    await spread.pages.pending?.value
    #expect(spread.selections == expected)
  }

  @Test func inactivePreviewMustStillOwnThePointToTurn() async {
    for covered in [false, true] {
      var owner: pid_t? = 12
      var selections = [PreviewSwipe.Direction?]()
      let pages = PreviewPageTurn(
        active: { nil }, previewAt: { _ in owner },
        navigation: { _, _ in
          .spread { direction, _ in
            selections.append(direction)
            return true
          }
        })
      pages.observe(ScrollPacket(x: -100, y: 0, phase: 1), at: point) { _ in
        Issue.record("Sent a discrete swipe to another app")
      }
      if covered { owner = nil }
      await pages.pending?.value
      #expect(selections == (covered ? [] : [.next]))
    }
  }

  @Test func rejectedSpreadSelectionCannotTurnLaterOnRelease() async {
    let spread = Spread()
    spread.available = false
    spread.scroll(100, phase: 1)
    await spread.pages.pending?.value
    #expect(spread.selections == [.previous])
    spread.available = true
    spread.scroll(0, phase: 4)
    await spread.pages.pending?.value
    #expect(spread.selections == [.previous])
  }

  @Test func shortSpreadFlickOnlyTurnsOnRelease() async {
    let spread = Spread()
    spread.scroll(-72, phase: 1)
    await spread.pages.pending?.value
    #expect(spread.selections.isEmpty)
    spread.time += .milliseconds(90)
    spread.scroll(0, phase: 4)
    await spread.pages.pending?.value
    #expect(spread.selections == [.next])
  }

  @Test func spreadSwipesInOneBatchKeepTheirOrder() async {
    let spread = Spread()
    for delta in [-100, 100] {
      spread.scroll(delta, phase: 1)
      spread.scroll(0, phase: 4)
    }
    await spread.pages.pending?.value
    #expect(spread.selections == [.next, .previous])
  }

  @Test(arguments: [true, false])
  func newTouchWaitsForThePriorPanAndEndsOnPageTakeover(batched: Bool) async {
    let begin = ScrollPacket(x: 0, y: 0, phase: 1)
    let move = ScrollPacket(x: -90, y: 0, phase: 2)
    let lift = ScrollPacket(x: 0, y: 0, phase: 4)
    let coast = ScrollPacket(x: -12, y: 0, momentum: 1)
    let tail = ScrollPacket(x: -4, y: 0, momentum: 2)
    let stop = ScrollPacket(x: 0, y: 0, momentum: 3)
    let touch = ScrollPacket(x: 0, y: 0, phase: 128)
    let cancel = ScrollPacket(x: 0, y: 0, phase: 8)
    let first = [begin, move, lift, coast, touch, tail]
    let second = [begin, move, lift, coast, tail, stop]

    for fitted in [true, false] {
      var lookups = 0
      var sent = [ScrollPacket]()
      var atTurn = [[ScrollPacket]]()
      let pages = PreviewPageTurn(
        now: { start }, active: { 12 }, previewAt: { _ in 12 }, keepReady: { false },
        navigation: { _, _ in
          lookups += 1
          return fitted && lookups == 2 ? .fittedPage : .scroll
        })
      let pointer = RemotePointer(
        gestures: NativeGestureReceiver(
          pages: pages, isPreview: { true }, deliver: { _ in atTurn.append(sent) }),
        bounds: { CGRect(x: 0, y: 0, width: 400, height: 301) },
        post: { if let packet = RemotePointer.scrollPacket($0) { sent.append(packet) } })
      pointer.enter(at: 0.5, from: .full)
      for packet in first.prefix(4) { pointer.scroll(packet) }
      if !batched { await pages.pending?.value }
      for packet in first.dropFirst(4) { pointer.scroll(packet) }
      for packet in second { pointer.scroll(packet) }
      await pages.pending?.value

      let expected = first + [stop] + (fitted ? [cancel] : second)
      #expect(sent == expected)
      #expect(atTurn == (fitted ? [expected] : []))
      pointer.release()
      #expect(sent == expected)
    }
  }

  @Test func twoPageTurnsKeepAnInterveningCancelledTouchInOrder() async {
    var events = [String]()
    let pages = PreviewPageTurn(
      now: { start }, active: { 12 }, previewAt: { _ in 12 }, keepReady: { false },
      navigation: { _, _ in
        .spread { direction, _ in
          events.append(direction == .next ? "next" : "previous")
          return true
        }
      })
    for (phase, x): (Int64, Int) in [
      (1, -90), (4, 0), (128, 0), (8, 0), (128, 0), (1, 90), (4, 0),
    ] {
      pages.observe(
        ScrollPacket(x: x, y: 0, phase: phase), at: point,
        forward: { events.append("phase \($0.phase)") },
        turn: { _ in Issue.record("Unexpected discrete swipe") })
    }
    await pages.pending?.value
    #expect(events == ["next", "phase 128", "phase 8", "phase 128", "previous"])
  }

  @Test func aFailedSeekHandsTheOriginalTouchBackToThePan() async {
    let pages = PreviewPageTurn(
      now: { start }, active: { 12 }, previewAt: { _ in 12 }, keepReady: { false },
      navigation: { _, _ in .continuous { _ in false } })
    var sent = [ScrollPacket]()
    let pointer = RemotePointer(
      gestures: NativeGestureReceiver(
        pages: pages, deliver: { _ in Issue.record("Unexpected page turn") }),
      bounds: { CGRect(x: 0, y: 0, width: 400, height: 301) },
      post: { if let packet = RemotePointer.scrollPacket($0) { sent.append(packet) } })
    pointer.enter(at: 0.5, from: .full)
    let pan = [
      ScrollPacket(x: 0, y: 0, phase: 128), ScrollPacket(x: -90, y: 0, phase: 1),
      ScrollPacket(x: 0, y: 0, phase: 4), ScrollPacket(x: -8, y: 0, momentum: 1),
    ]
    for packet in pan { pointer.scroll(packet) }
    await pages.pending?.value
    #expect(sent == pan)
    pointer.scroll(ScrollPacket(x: -2, y: 0, momentum: 2))
    pointer.release()
    #expect(
      sent == pan + [
        ScrollPacket(x: -2, y: 0, momentum: 2), ScrollPacket(x: 0, y: 0, momentum: 3),
      ])
  }

  @Test(arguments: [true, false])
  func zoomedPansAndVerticalScrollKeepTheirPhasesAndMomentum(resolveBeforeMovement: Bool)
    async throws
  {
    let routes: [(Bool, PreviewNavigation)] = [
      (true, .scroll), (false, .scroll), (false, .page),
      (
        false,
        .continuous { _ in
          Issue.record("Vertical pan moved the scrollbar directly")
          return false
        }
      ),
    ]
    for (horizontal, route) in routes {
      let pages = PreviewPageTurn(
        now: { start }, active: { 12 }, previewAt: { _ in 12 }, navigation: { _, _ in route })
      var sent = [CGEvent]()
      let receiver = NativeGestureReceiver(
        pages: pages, isPreview: { true },
        deliver: { _ in
          Issue.record("Unexpected page swipe during scrolling")
        })
      let pointer = RemotePointer(
        gestures: receiver, bounds: { CGRect(x: 0, y: 0, width: 400, height: 301) },
        post: { sent.append($0) })
      pointer.enter(at: 0.5, from: .full)
      sent.removeAll()
      func packet(_ delta: Int, phase: Int64 = 0, momentum: Int64 = 0) -> ScrollPacket {
        ScrollPacket(
          x: horizontal ? delta : 0, y: horizontal ? 0 : delta, phase: phase, momentum: momentum)
      }
      let packets = [
        packet(0, phase: 1), packet(-130, phase: 2), packet(-50, phase: 2),
        packet(0, phase: 4), packet(-10, momentum: 1), packet(-6, momentum: 2),
        packet(0, momentum: 3),
      ]
      pointer.scroll(packets[0])
      if resolveBeforeMovement { await pages.pending?.value }
      pointer.scroll(packets[1])
      pointer.gesture(try nativeSwipe(horizontal ? 4 : 2))
      for packet in packets.dropFirst(2) { pointer.scroll(packet) }
      await pages.pending?.value
      #expect(sent.count == packets.count)
      #expect(sent.compactMap(RemotePointer.scrollPacket) == packets)
    }
  }

  @Test(arguments: [false, true])
  func lateScrollChangeCannotBounceAFittedSpread(afterLayout: Bool) async {
    let spread = Spread()
    spread.scroll(0, phase: 1)
    spread.scroll(-60, phase: 2)
    spread.scroll(0, phase: 4)
    if afterLayout { await spread.pages.pending?.value }
    spread.scroll(-35, phase: 2)
    spread.scroll(0, momentum: 1)
    spread.scroll(-28, momentum: 2)
    spread.scroll(0, momentum: 3)
    await spread.pages.pending?.value
    spread.scroll(100, phase: 1)
    spread.scroll(0, phase: 4)
    await spread.pages.pending?.value
    #expect(spread.selections == [.next, .previous])
  }

  @Test(arguments: [false, true])
  func duplicateLiftCannotEscapeOrResetTheSpreadDeadline(afterLayout: Bool) async {
    for duplicateFirst in [true, false] {
      for delay in [35, 200] {
        let spread = Spread()
        spread.scroll(0, phase: 1)
        spread.scroll(-25, phase: 2)
        spread.scroll(-35, phase: 2)
        spread.time += .milliseconds(280)
        spread.scroll(0, phase: 4)
        if afterLayout { await spread.pages.pending?.value }
        spread.time += .milliseconds(delay)
        if duplicateFirst { spread.scroll(0, phase: 4) }
        spread.scroll(-35, phase: 2)
        if !duplicateFirst { spread.scroll(0, phase: 4) }
        spread.scroll(0, momentum: 1)
        spread.scroll(-16, momentum: 2)
        spread.scroll(0, momentum: 3)
        await spread.pages.pending?.value
        #expect(spread.selections == (delay < 200 ? [.next] : []))
      }
    }
  }

  @Test(arguments: [false, true])
  func lateScrollChangeCompletesSlowSpreadWithinOriginalDeadline(resolved: Bool) async {
    for vertical in [false, true] {
      for sign in [-1, 1] {
        let spread = Spread()
        spread.scroll(0, vertical: vertical, phase: 1)
        spread.scroll(sign * 60, vertical: vertical, phase: 2)
        spread.time += .milliseconds(280)
        spread.scroll(0, vertical: vertical, phase: 4)
        if resolved { await spread.pages.pending?.value }
        #expect(spread.selections.isEmpty)
        spread.time += .milliseconds(35)
        spread.scroll(sign * 35, vertical: vertical, phase: 2)
        spread.scroll(sign * 35, vertical: vertical, phase: 2)
        spread.scroll(0, momentum: 1)
        spread.scroll(sign * 28, vertical: vertical, momentum: 2)
        spread.scroll(0, momentum: 3)
        await spread.pages.pending?.value
        #expect(spread.selections == [sign < 0 ? .next : .previous])
      }
    }
  }

  @Test(arguments: [false, true])
  func splitTailMatchesOneReadAtTheFullSpreadThreshold(resolved: Bool) async {
    for vertical in [false, true] {
      for sign in [-1, 1] {
        for deltas in [[25], [8, 11, 6], [24, 1]] {
          let spread = Spread()
          spread.scroll(0, phase: 1)
          spread.scroll(sign * 55, vertical: vertical, phase: 2)
          spread.time += .milliseconds(280)
          spread.scroll(0, phase: 4)
          if resolved { await spread.pages.pending?.value }
          for delta in deltas {
            spread.time += .milliseconds(18)
            spread.scroll(sign * delta, vertical: vertical, phase: 2)
            if resolved { await spread.pages.pending?.value }
          }
          spread.scroll(sign * 10, vertical: vertical, phase: 4)
          spread.scroll(0, momentum: 1)
          spread.scroll(sign * 16, vertical: vertical, momentum: 2)
          spread.scroll(0, momentum: 3)
          await spread.pages.pending?.value
          #expect(spread.selections == [sign < 0 ? .next : .previous])
        }
      }
    }
  }

  @Test(arguments: [false, true])
  func spreadAcceptsFirstMotionOnLift(vertical: Bool) async {
    for sign in [-1, 1] {
      let spread = Spread()
      spread.scroll(0, phase: 1)
      spread.scroll(sign * 95, vertical: vertical, phase: 4)
      await spread.pages.pending?.value
      #expect(spread.selections == [sign < 0 ? .next : .previous])
    }
  }

  @Test(arguments: [false, true])
  func splitApproachCountsLiftMotionOnceWithinOriginalDeadline(vertical: Bool) async {
    for delay in [0, 199, 200] {
      for sign in [-1, 1] {
        let spread = Spread()
        spread.scroll(0, phase: 1)
        spread.scroll(sign * 39, vertical: vertical, phase: 2)
        spread.time += .milliseconds(280)
        spread.scroll(sign * 16, vertical: vertical, phase: 4)
        if delay > 0 { await spread.pages.pending?.value }
        spread.scroll(sign * 24, vertical: vertical, phase: 2)
        await spread.pages.pending?.value
        #expect(spread.selections.isEmpty)
        spread.time += .milliseconds(delay)
        spread.scroll(sign, vertical: vertical, phase: 2)
        spread.scroll(0, momentum: 1)
        spread.scroll(sign * 16, vertical: vertical, momentum: 2)
        spread.scroll(0, momentum: 3)
        await spread.pages.pending?.value
        let direction: PreviewSwipe.Direction = sign < 0 ? .next : .previous
        #expect(spread.selections == (delay < 200 ? [direction] : []))
      }
    }
  }

  @Test func liftMotionRemainsOneOriginalPacketWhenZoomed() async {
    let pages = PreviewPageTurn(
      now: { start }, active: { 12 }, previewAt: { _ in 12 }, navigation: { _, _ in .scroll })
    let pan = [
      ScrollPacket(x: 0, y: 0, phase: 1),
      ScrollPacket(x: 3, y: -95, phase: 4),
      ScrollPacket(x: 0, y: -7, momentum: 1),
      ScrollPacket(x: 0, y: 0, momentum: 3),
    ]
    var sent = [ScrollPacket]()
    for packet in pan {
      pages.observe(
        packet, at: .zero, forward: { sent.append($0) },
        turn: { _ in Issue.record("Zoomed pan turned a page") })
    }
    await pages.pending?.value
    #expect(sent == pan)
  }

  @Test func liftMotionCannotReverseAnApproachOrReviveACancellation() async {
    for phase in [Int64(4), Int64(8)] {
      let spread = Spread()
      spread.scroll(-55, phase: 1)
      spread.scroll(phase == 4 ? 12 : -12, phase: phase)
      spread.scroll(-45, phase: 2)
      await spread.pages.pending?.value
      #expect(spread.selections.isEmpty)
    }
  }

  @Test func splitTailKeepsTheFirstLiftAndStopsAtContactBoundaries() async {
    enum Boundary: CaseIterable {
      case short, reversal, wrongAxis, momentum, cancelled, focus, nextContact, expired, inTime
    }
    for boundary in Boundary.allCases {
      let spread = Spread()
      spread.scroll(-55, phase: 1)
      spread.time += .milliseconds(280)
      spread.scroll(0, phase: 4)
      await spread.pages.pending?.value
      spread.time += .milliseconds(120)
      spread.scroll(-12, phase: 2)
      await spread.pages.pending?.value
      #expect(spread.selections.isEmpty)
      switch boundary {
      case .reversal: spread.scroll(3, phase: 2)
      case .wrongAxis: spread.scroll(-4, vertical: true, phase: 2)
      case .momentum: spread.scroll(-4, momentum: 1)
      case .cancelled: spread.scroll(0, phase: 8)
      case .focus:
        spread.owner = nil
        spread.scroll(-4, phase: 2)
        spread.owner = 12
      case .nextContact: spread.scroll(0, phase: 1)
      default: break
      }
      spread.time += .milliseconds(boundary == .expired ? 80 : 79)
      spread.scroll(boundary == .short ? -12 : -20, phase: 2)
      await spread.pages.pending?.value
      #expect(spread.selections == (boundary == .inTime ? [.next] : []))
    }
  }

  @Test func lateScrollChangeCannotReviveDiscardedOrReversedMotion() async {
    enum Boundary: CaseIterable {
      case expired, cancelled, focus, reversal, crossedAxis, momentum, small, expiredInQueue
    }
    for boundary in Boundary.allCases {
      let spread = Spread()
      spread.scroll(0, phase: 1)
      spread.scroll(boundary == .small ? -10 : -60, phase: 2)
      spread.time += .milliseconds(280)
      spread.scroll(0, phase: boundary == .cancelled ? 8 : 4)
      await spread.pages.pending?.value
      switch boundary {
      case .expired: spread.time += .milliseconds(200)
      case .focus: spread.owner = nil
      case .momentum: spread.scroll(0, momentum: 1)
      default: break
      }
      spread.scroll(
        boundary == .reversal ? 180 : -90, vertical: boundary == .crossedAxis, phase: 2)
      if boundary == .expiredInQueue { spread.time += .milliseconds(200) }
      await spread.pages.pending?.value
      #expect(spread.selections.isEmpty, "Unexpected turn at \(boundary)")
    }
  }

  @Test(arguments: [true, false])
  func secondLiftWithMotionUsesOriginalSpreadDeadline(vertical: Bool) async {
    for resolved in [false, true] {
      for delay in [199, 200] {
        let spread = Spread()
        spread.scroll(0, vertical: vertical, phase: 1)
        spread.scroll(-60, vertical: vertical, phase: 2)
        spread.time += .milliseconds(280)
        spread.scroll(0, vertical: vertical, phase: 4)
        if resolved { await spread.pages.pending?.value }
        spread.time += .milliseconds(delay)
        spread.scroll(-35, vertical: vertical, phase: 4)
        await spread.pages.pending?.value
        #expect(spread.selections == (delay < 200 ? [.next] : []))
      }
    }
  }

  @Test(arguments: [false, true], [Int64(4), Int64(8)])
  func secondTerminatorWithMotionStaysInThePan(resolved: Bool, phase: Int64) async {
    let pages = PreviewPageTurn(
      now: { start }, active: { 12 }, previewAt: { _ in 12 }, navigation: { _, _ in .scroll })
    var sent = [ScrollPacket]()
    let pointer = RemotePointer(
      gestures: NativeGestureReceiver(
        pages: pages, deliver: { _ in Issue.record("Unexpected page action") }),
      bounds: { CGRect(x: 0, y: 0, width: 400, height: 301) },
      post: { if let packet = RemotePointer.scrollPacket($0) { sent.append(packet) } })
    pointer.enter(at: 0.5, from: .full)
    let begin = ScrollPacket(x: 0, y: 0, phase: 1)
    let motion = ScrollPacket(x: 10, y: -60, phase: 2)
    let lift = ScrollPacket(x: 0, y: 0, phase: 4)
    for packet in [begin, motion, lift] { pointer.scroll(packet) }
    if resolved { await pages.pending?.value }
    pointer.scroll(ScrollPacket(x: 6, y: -35, phase: phase))
    if !resolved { #expect(sent.isEmpty) }
    await pages.pending?.value
    pointer.release()
    let extra = ScrollPacket(x: 6, y: -35, phase: resolved ? 0 : 2)
    #expect(sent == (resolved ? [begin, motion, lift, extra] : [begin, motion, extra, lift]))
  }

  @Test func lateScrollChangesStayBeforeBufferedLiftAndMomentum() async {
    let pages = PreviewPageTurn(
      now: { start }, active: { 12 }, previewAt: { _ in 12 }, navigation: { _, _ in .scroll })
    var sent = [CGEvent]()
    let pointer = RemotePointer(
      gestures: NativeGestureReceiver(
        pages: pages, deliver: { _ in Issue.record("Unexpected turn") }),
      bounds: { CGRect(x: 0, y: 0, width: 400, height: 301) },
      post: { sent.append($0) })
    pointer.enter(at: 0.5, from: .full)
    sent.removeAll()
    let pan = [
      ScrollPacket(x: 0, y: 0, phase: 1), ScrollPacket(x: -60, y: 0, phase: 2),
      ScrollPacket(x: -30, y: 0, phase: 2), ScrollPacket(x: -5, y: 0, phase: 2),
      ScrollPacket(x: 0, y: 0, phase: 4), ScrollPacket(x: 0, y: 0, momentum: 1),
      ScrollPacket(x: -28, y: 0, momentum: 2), ScrollPacket(x: 0, y: 0, momentum: 3),
    ]
    for index in [0, 1, 4, 2, 3, 4, 5, 6, 7] { pointer.scroll(pan[index]) }
    #expect(sent.isEmpty)
    await pages.pending?.value
    pointer.release()
    #expect(sent.compactMap(RemotePointer.scrollPacket) == pan)
    #expect(sent.map(\.timestamp) == sent.map(\.timestamp).sorted())
  }

  @Test func lateScrollChangePreservesDeliveredPansAndIndependentWheelInput() async {
    let pages = PreviewPageTurn(
      now: { start }, active: { 12 }, previewAt: { _ in 12 }, navigation: { _, _ in .scroll })
    var sent = [Int]()
    func scroll(_ x: Int, phase: Int64) {
      pages.observe(
        ScrollPacket(x: x, y: 0, phase: phase), at: point, forward: { sent.append($0.x) },
        turn: { _ in Issue.record("Unexpected turn") })
    }
    scroll(0, phase: 1)
    scroll(-60, phase: 2)
    scroll(0, phase: 4)
    await pages.pending?.value
    #expect(sent == [0, -60, 0])
    scroll(-35, phase: 2)
    scroll(10, phase: 0)
    #expect(sent == [0, -60, 0, -35, 10])
    scroll(0, phase: 128)
    scroll(0, phase: 4)
    #expect(sent == [0, -60, 0, -35, 10, 0, 0])
  }

  @Test func lateScrollChangeCannotReopenAnExpiredOrConsumedContact() async {
    for delay in [0, 200] {
      var time = start
      var turns = 0
      let pages = PreviewPageTurn(
        now: { time }, active: { 12 }, previewAt: { _ in 12 }, navigation: { _, _ in .fittedPage })
      var sent = [CGEvent]()
      let pointer = RemotePointer(
        gestures: NativeGestureReceiver(pages: pages, deliver: { _ in turns += 1 }),
        bounds: { CGRect(x: 0, y: 0, width: 400, height: 301) },
        post: { sent.append($0) })
      pointer.enter(at: 0.5, from: .full)
      sent.removeAll()
      pointer.scroll(ScrollPacket(x: 0, y: 95, phase: 1))
      pointer.scroll(ScrollPacket(x: 0, y: 0, phase: 4))
      time += .milliseconds(delay)
      pointer.scroll(ScrollPacket(x: 0, y: 35, phase: 2))
      await pages.pending?.value
      pointer.release()
      #expect(sent.isEmpty)
      #expect(turns == (delay == 0 ? 1 : 0))
    }
  }

  @Test func smallSidewaysDriftDoesNotClaimAVerticalPan() async {
    let pages = PreviewPageTurn(
      now: { start }, active: { 12 }, previewAt: { _ in 12 }, navigation: { _, _ in .page })
    let receiver = NativeGestureReceiver(
      pages: pages, deliver: { _ in Issue.record("Turned a page") })
    let pan = [
      ScrollPacket(x: 3, y: 0, phase: 1), ScrollPacket(x: 0, y: -120, phase: 2),
      ScrollPacket(x: 0, y: 0, phase: 4),
    ]
    var sent = [ScrollPacket]()
    for packet in pan {
      receiver.scroll(packet, at: point) { sent.append($0) }
      await pages.pending?.value
    }
    #expect(sent == pan)
  }

  @MainActor private final class Progress {
    var values = [Double]()
    var firstWrite: (() -> Void)?
    var writable = true

    func record(_ value: Double) async -> Bool {
      values.append(value)
      if values.count == 1 {
        firstWrite?()
        firstWrite = nil
      }
      return writable
    }
  }

  @Test func failedFirstWriteReplaysBufferedPanAndKeepsForwarding() async {
    let progress = Progress()
    progress.writable = false
    let pages = PreviewPageTurn(
      now: { start }, active: { 12 }, previewAt: { _ in 12 },
      navigation: { _, _ in .continuous(progress.record) })
    let receiver = NativeGestureReceiver(
      pages: pages, deliver: { _ in Issue.record("Turned a page") })
    let pan = [
      ScrollPacket(x: 0, y: 0, phase: 1), ScrollPacket(x: -40, y: 0, phase: 2),
      ScrollPacket(x: -60, y: 0, phase: 2), ScrollPacket(x: 0, y: 0, phase: 4),
      ScrollPacket(x: -12, y: 0, momentum: 1), ScrollPacket(x: 0, y: 0, momentum: 3),
    ]
    var sent = [ScrollPacket]()
    for packet in pan.prefix(2) { receiver.scroll(packet, at: point) { sent.append($0) } }
    await pages.pending?.value
    #expect(sent == Array(pan.prefix(2)))
    for packet in pan.dropFirst(2) { receiver.scroll(packet, at: point) { sent.append($0) } }
    await pages.pending?.value
    #expect(progress.values.count == 1)
    #expect(sent == pan)
  }

  @Test func verticalPanWaitsForThePreviousFlickToSettle() async {
    let progress = Progress()
    let pages = PreviewPageTurn(
      now: { start }, active: { 12 }, previewAt: { _ in 12 },
      navigation: { _, _ in .continuous(progress.record) })
    let receiver = NativeGestureReceiver(
      pages: pages, deliver: { _ in Issue.record("Turned twice") })
    let pan = [
      ScrollPacket(x: 0, y: -12, phase: 1), ScrollPacket(x: 0, y: -120, phase: 2),
      ScrollPacket(x: 0, y: 0, phase: 4),
    ]
    var sent = [ScrollPacket]()
    progress.firstWrite = {
      for packet in pan {
        receiver.scroll(packet, at: point) { sample in
          #expect(progress.values.last == 1)
          sent.append(sample)
        }
      }
    }
    receiver.scroll(ScrollPacket(x: -85, y: 0, phase: 1), at: point)
    receiver.scroll(ScrollPacket(x: 0, y: 0, phase: 4), at: point)
    await pages.pending?.value
    #expect(progress.values.last == 1)
    #expect(sent == pan)
  }

  @Test func continuousScrollTracksBeforeReleaseAndSettlesOnePageBothWays() async throws {
    for sign in [1, -1] {
      let progress = Progress()
      let pages = PreviewPageTurn(
        now: { start }, active: { 12 }, previewAt: { _ in 12 },
        navigation: { _, _ in .continuous(progress.record) })
      let receiver = NativeGestureReceiver(
        pages: pages, isPreview: { true },
        deliver: { _ in Issue.record("Continuous scroll also delivered a discrete swipe") })
      let pointer = RemotePointer(
        gestures: receiver, bounds: { CGRect(x: 0, y: 0, width: 400, height: 301) },
        post: { event in
          if event.type == .scrollWheel { Issue.record("Forwarded raw scroll while paging") }
        })
      pointer.enter(at: 0.5, from: .full)
      pointer.scroll(ScrollPacket(x: 0, y: 0, phase: 1))
      pointer.scroll(ScrollPacket(x: -40 * sign, y: 0, phase: 2))
      await pages.pending?.value
      let early = try #require(progress.values.last)
      #expect(early * Double(sign) > 0 && abs(early) < 1)
      pointer.scroll(ScrollPacket(x: -90 * sign, y: 0, phase: 2))
      await pages.pending?.value
      let later = try #require(progress.values.last)
      #expect((later - early) * Double(sign) > 0)
      pointer.scroll(ScrollPacket(x: 0, y: 0, phase: 4))
      await pages.pending?.value
      #expect(progress.values.last == Double(sign))
      let completed = progress.values
      pointer.scroll(ScrollPacket(x: -30 * sign, y: 0, momentum: 1))
      pointer.scroll(ScrollPacket(x: 0, y: 0, momentum: 3))
      pointer.gesture(try nativeSwipe(sign == 1 ? 4 : 8))
      await pages.pending?.value
      #expect(progress.values == completed)
    }
  }

  @Test func reversalOrCancellationReturnsToTheOriginalPosition() async throws {
    for cancelled in [false, true] {
      let progress = Progress()
      let pages = PreviewPageTurn(
        now: { start }, active: { 12 }, previewAt: { _ in 12 },
        navigation: { _, _ in .continuous(progress.record) })
      let receiver = NativeGestureReceiver(
        pages: pages, deliver: { _ in Issue.record("Turned a cancelled page") })
      receiver.scroll(ScrollPacket(x: -120, y: 0, phase: 1), at: point)
      await pages.pending?.value
      let initial = try #require(progress.values.last)
      #expect(initial > 0)
      if !cancelled {
        receiver.scroll(ScrollPacket(x: 105, y: 0, phase: 2), at: point)
        await pages.pending?.value
        let reversed = try #require(progress.values.last)
        #expect(reversed >= 0 && reversed < initial)
      }
      receiver.scroll(ScrollPacket(x: 0, y: 0, phase: cancelled ? 8 : 4), at: point)
      await pages.pending?.value
      #expect(progress.values.last == 0)
    }
  }

  @Test func simultaneousDiscreteSwipeCannotDoubleTurnOrOverridePan() async throws {
    let packet = try nativeSwipe(4)
    for fits in [true, false] {
      for during in [true, false] {
        var output = [CGEvent]()
        let pages = PreviewPageTurn(
          now: { start }, active: { 12 }, previewAt: { _ in 12 },
          navigation: { _, _ in fits ? .page : .scroll })
        let receiver = NativeGestureReceiver(
          pages: pages, isPreview: { true }, deliver: { output.append($0) })
        receiver.scroll(ScrollPacket(x: -150, y: 0, phase: 1), at: point)
        if during { receiver.receive(packet, at: point) }
        receiver.scroll(ScrollPacket(x: 0, y: 0, phase: 4), at: point)
        await pages.pending?.value
        if !during { receiver.receive(packet, at: point) }
        #expect(output.count == (fits ? 1 : 0))
      }
    }
  }

  @Test(arguments: [0, 175, 305])
  func swipePairingUsesSenderTimeWithoutExtendingTheLocalDeadline(_ arrival: Int) async throws {
    let lift: CGEventTimestamp = 42_000_000_000
    for delta: UInt64 in [0, 170_000_000, 199_999_999, 200_000_000, 230_000_000] {
      for resolved in [false, true] {
        var time = start
        var selections = 0
        var discrete = 0
        let pages = PreviewPageTurn(
          now: { time }, active: { 12 }, previewAt: { _ in 12 },
          navigation: { _, _ in
            .spread { _, _ in
              selections += 1
              return true
            }
          })
        let receiver = NativeGestureReceiver(
          pages: pages, isPreview: { true }, deliver: { _ in discrete += 1 })
        receiver.scroll(.init(x: -98, y: 0, phase: 1), at: point)
        let end = ScrollPacket(x: 0, y: 0, phase: 4)
        receiver.scroll(end.recordingContactTime(at: lift), at: point)
        if resolved { await pages.pending?.value }
        time += .milliseconds(arrival)
        receiver.scroll(end.recordingContactTime(at: lift + 50_000_000), at: point)
        receiver.receive(try nativeSwipe(4, at: lift + delta), at: point)
        await pages.pending?.value
        #expect(selections == (resolved || arrival < 200 ? 1 : 0))
        #expect(discrete == (delta >= 200_000_000 ? 1 : 0))
      }
    }
  }

  @Test(arguments: [149, 150, 199, 200])
  func discreteSwipeSharesTheOriginalLiftDeadline(_ delay: Int) async throws {
    let packet = try nativeSwipe(4)
    let pan = [ScrollPacket(x: -100, y: 0, phase: 1), ScrollPacket(x: 0, y: 0, phase: 4)]
    for fits in [false, true] {
      for resolved in [false, true] {
        var time = start
        var selections = [PreviewSwipe.Direction?]()
        var discrete = 0
        var scrolls = [ScrollPacket]()
        let pages = PreviewPageTurn(
          now: { time }, active: { 12 }, previewAt: { _ in 12 },
          navigation: { _, _ in
            guard fits else { return .scroll }
            return .spread { direction, _ in
              selections.append(direction)
              return true
            }
          })
        let receiver = NativeGestureReceiver(
          pages: pages, isPreview: { true }, deliver: { _ in discrete += 1 })
        for sample in pan { receiver.scroll(sample, at: point) { scrolls.append($0) } }
        if resolved { await pages.pending?.value }
        time += .milliseconds(delay)
        receiver.receive(packet, at: point)
        await pages.pending?.value

        // At the cutoff a new standalone swipe is independent. An unfinished
        // layout must still discard its expired scroll without posting it.
        let accepted = resolved || delay < 200
        #expect(scrolls == (!fits && accepted ? pan : []))
        #expect(selections == (fits && accepted ? [.next] : []))
        #expect(discrete == (delay == 200 ? 1 : 0))
      }
    }
  }

  @Test(arguments: [false, true])
  func scrollOverAnotherAppBypassesForegroundPreview(vertical: Bool) async {
    for drift: CGFloat in [5, 6] {
      var time = start
      var forwarded: [ScrollPacket] = []
      var queries = 0
      let pages = PreviewPageTurn(
        now: { time }, active: { 12 }, previewAt: { _ in nil },
        navigation: { _, _ in
          queries += 1
          return .scroll
        })
      func motion(_ distance: Int, _ phase: Int64, _ momentum: Int64 = 0) -> ScrollPacket {
        ScrollPacket(
          x: vertical ? 0 : distance, y: vertical ? distance : 0, phase: phase, momentum: momentum)
      }
      let packets = [
        motion(0, 128), motion(0, 8), motion(0, 1), motion(-39, 2), motion(-41, 4),
        motion(-7, 0, 1), motion(-3, 0, 2), motion(0, 0, 3),
      ]
      for packet in packets {
        pages.observe(
          packet, at: point, forward: { forwarded.append($0) },
          turn: { _ in Issue.record("Turned a Preview page over another app") })
      }
      // The pan must already be in macOS before a drift or an expired
      // page action could discard buffered packets.
      #expect(forwarded == packets)
      time += .milliseconds(200)
      let pending = pages.pending
      pages.moved(to: CGPoint(x: point.x + drift, y: point.y))
      await pending?.value
      #expect(queries == 0)
      #expect(forwarded == packets)
      pages.cancel()
    }
  }

  @Test(arguments: [199, 200, 710])
  func queuedSwipesSkipExpiredLayoutChecks(_ age: Int) async {
    var time = start
    var queries = [Int]()
    var turns = [Int]()
    let pages = PreviewPageTurn(
      now: { time }, active: { 12 }, previewAt: { _ in 12 }, keepReady: { false },
      navigation: { _, point in
        queries.append(Int(point.x))
        time += .milliseconds(112)
        return .fittedPage
      })
    func swipe(_ id: Int) {
      for packet in [
        ScrollPacket(x: -95, y: 0, phase: 1), ScrollPacket(x: 0, y: 0, phase: 4),
        ScrollPacket(x: -13, y: 0, momentum: 1), ScrollPacket(x: 0, y: 0, momentum: 3),
      ] {
        pages.observe(
          packet, at: CGPoint(x: id, y: 62),
          forward: { _ in Issue.record("Fitted page received a raw scroll") },
          turn: { _ in turns.append(id) })
      }
    }

    swipe(1)
    time += .milliseconds(age)
    swipe(2)
    await pages.pending?.value

    // At 199 ms the first lookup is allowed to start but ends too late.
    // From 200 ms on, it must leave the second swipe its full budget.
    #expect(queries == (age < 200 ? [1, 2] : [2]))
    #expect(turns == (age < 200 ? [] : [2]))
  }

  @Test(arguments: [199, 200])
  func fullQueueKeepsItsInFlightLookupAndReclaimsOnlyExpiredWaiters(_ age: Int) async {
    var time = start
    var queries = [Int]()
    var turns = [Int]()
    var forwarded = [Int]()
    var gate: CheckedContinuation<Void, Never>?
    let pages = PreviewPageTurn(
      now: { time }, active: { 12 }, previewAt: { _ in 12 }, keepReady: { false },
      navigation: { _, point in
        queries.append(Int(point.x))
        if point.x == 1 { await withCheckedContinuation { gate = $0 } }
        return .fittedPage
      })
    func swipe(_ id: Int) {
      for packet in [ScrollPacket(x: -95, y: 0, phase: 1), ScrollPacket(x: 0, y: 0, phase: 4)] {
        pages.observe(
          packet, at: CGPoint(x: id, y: 62), forward: { _ in forwarded.append(id) },
          turn: { _ in turns.append(id) })
      }
    }

    swipe(1)
    while gate == nil { await Task.yield() }
    swipe(2)
    time += .milliseconds(100)
    swipe(3)
    time = start + .milliseconds(age)
    swipe(4)
    gate?.resume()
    await pages.pending?.value

    #expect(queries == (age < 200 ? [1, 2, 3] : [1, 3, 4]))
    #expect(turns == (age < 200 ? [1, 2, 3] : [3, 4]))
    #expect(forwarded == (age < 200 ? [4, 4] : []))
  }

  @Test func slowLayoutCheckDropsAnExpiredTurn() async {
    var time = start
    let pages = PreviewPageTurn(
      now: { time }, active: { 12 }, previewAt: { _ in 12 },
      navigation: { _, _ in
        time += .milliseconds(201)
        return .page
      })
    let receiver = NativeGestureReceiver(
      pages: pages,
      deliver: { _ in
        Issue.record("Posted a late swipe")
      })
    receiver.scroll(ScrollPacket(x: -150, y: 0, phase: 1), at: point)
    receiver.scroll(ScrollPacket(x: 0, y: 0, phase: 4), at: point)
    await pages.pending?.value
    #expect(time > start)
  }

  @Test func smallLiftOffDriftDoesNotCancelPendingInput() async {
    for delta: CGFloat in [1, 4, 20] {
      var deliveries = 0
      let pages = PreviewPageTurn(
        now: { start }, active: { 12 }, previewAt: { _ in 12 }, navigation: { _, _ in .page })
      let receiver = NativeGestureReceiver(pages: pages, deliver: { _ in deliveries += 1 })
      receiver.scroll(ScrollPacket(x: -150, y: 0, phase: 1), at: point)
      receiver.scroll(ScrollPacket(x: 0, y: 0, phase: 4), at: point)
      pages.moved(to: CGPoint(x: point.x + delta, y: point.y))
      await pages.pending?.value
      #expect(deliveries == (delta > 5 ? 0 : 1))
    }
  }

  @Test func interruptedOrUnfocusedSwipeNeverPostsLate() async {
    for interrupt in [true, false] {
      var output = [CGEvent]()
      var front: pid_t? = 12
      let pages = PreviewPageTurn(
        now: { start }, active: { front }, previewAt: { _ in 12 }, navigation: { _, _ in .page })
      let receiver = NativeGestureReceiver(pages: pages, deliver: { output.append($0) })
      receiver.scroll(ScrollPacket(x: -150, y: 0, phase: 1), at: point)
      receiver.scroll(ScrollPacket(x: 0, y: 0, phase: 4), at: point)
      let pending = pages.pending
      if interrupt { receiver.cancel(at: point) } else { front = nil }
      await pending?.value
      #expect(output.isEmpty)
    }
  }
}
