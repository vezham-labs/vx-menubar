import AppKit

// vx-bot/NOTE: Preview can absorb motion near Actual Size. Only correct an
// exact round trip. A different zoom target is always up to the user.
struct PreviewRoundTrip {
  private var origin = CGPoint.zero
  private var scale = 1.0
  private var firstEnd: ContinuousClock.Instant?
  private var reversing = false

  mutating func begin(at point: CGPoint, now: ContinuousClock.Instant = .now) -> Bool {
    if let firstEnd, now - firstEnd < .seconds(2), origin == point {
      self.firstEnd = nil
      reversing = true
      return true
    }
    self = Self()
    origin = point
    return false
  }

  mutating func change(_ delta: Double) {
    scale *= 1 + delta
  }

  mutating func end(now: ContinuousClock.Instant = .now) -> Bool {
    if reversing {
      defer { self = Self() }
      return abs(scale - 1) <= 0.000001
    }
    if abs(scale - 1) >= 0.01 { firstEnd = now }
    return false
  }

  static func adjustment(from start: CGSize, to current: CGSize) -> Double? {
    guard start.width > 0, start.height > 0, current.width > 0, current.height > 0 else {
      return nil
    }
    let ratio = start.width / current.width
    guard abs(start.width - current.width) > 0.5, abs(ratio - 1) <= 0.20,
      abs(ratio - start.height / current.height) < 0.001
    else { return nil }
    return ratio - 1
  }
}

// vx-bot/NOTE: Read only layout geometry in the focused PDF.
// Keep Accessibility IPC off the event tap and never fetch document text.
actor PreviewPage {
  let pid: pid_t
  private var initial: (AXUIElement, CGSize, ContinuousClock.Instant)?

  init(pid: pid_t) { self.pid = pid }

  @MainActor static var active: pid_t? {
    guard let app = NSWorkspace.shared.frontmostApplication,
      app.bundleIdentifier == "com.apple.Preview"
    else { return nil }
    return app.processIdentifier
  }

  // The frontmost app need not own the window below the pointer. Ignore
  // our mouse-transparent transition window when the user swipes again.
  @MainActor static func windowOwner(at point: CGPoint) -> pid_t? {
    let running = NSRunningApplication.runningApplications(
      withBundleIdentifier: "com.apple.Preview")
    guard !running.isEmpty, let screen = NSScreen.screens.first else { return nil }
    let location = CGPoint(x: point.x, y: screen.frame.maxY - point.y)
    var number = NSWindow.windowNumber(at: location, belowWindowWithWindowNumber: 0)
    if number > 0, NSApp?.window(withWindowNumber: number)?.ignoresMouseEvents == true {
      number = NSWindow.windowNumber(at: location, belowWindowWithWindowNumber: number)
    }
    guard let id = CGWindowID(exactly: number), id > 0,
      let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]],
      let pid = windows.first?[kCGWindowOwnerPID as String] as? pid_t,
      running.contains(where: { $0.processIdentifier == pid })
    else { return nil }
    return pid
  }

  func capture() {
    guard let (page, size) = measure() else { return }
    initial = (page, size, .now)
  }

  func adjustment(before firstUpdate: ContinuousClock.Instant) -> Double? {
    guard let (page, original, captured) = initial, captured < firstUpdate,
      !Task.isCancelled, let (current, size) = measure(),
      CFEqual(page, current)
    else { return nil }
    return PreviewRoundTrip.adjustment(from: original, to: size)
  }

  // vx-bot/NOTE: A single page can fit while its two-page spread still pans.
  // Check the full document against the viewport, even at either scroll limit.
  nonisolated static func fits(document: CGRect, viewport: CGRect, at point: CGPoint) -> Bool {
    guard !document.isEmpty, !viewport.isEmpty, viewport.contains(point),
      document.intersects(viewport), document.width <= viewport.width + 1
    else { return false }
    // vx-bot/NOTE: Elastic overscroll can displace a fitted PDF by hundreds
    // of points on release. Its width stays fixed during the bounce.
    var page = document
    if abs(document.width - viewport.width) <= 1 {
      page.origin.x = viewport.minX
      page.size.width = viewport.width
    }
    return page.contains(point)
  }

  @concurrent static func navigation(pid: pid_t, at point: CGPoint) async -> PreviewNavigation {
    let page = PreviewPage(pid: pid)
    return await page.navigation(at: point)
  }

  // Probe the focused PDF without moving the pointer, resolving turn targets
  // or requesting any page content. A swipe always resolves its own selection.
  @concurrent static func fittedWindow(pid: pid_t, at point: CGPoint? = nil) async
    -> PreviewTransition.Target?
  {
    await PreviewPage(pid: pid).fittedWindow(at: point)
  }

  private func fittedWindow(at contact: CGPoint?) -> PreviewTransition.Target? {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.06)
    guard !Task.isCancelled, let window = element(app, kAXFocusedWindowAttribute),
      let rect = frame(window), (value(window, "AXSheets") as? [AXUIElement] ?? []).isEmpty
    else { return nil }
    let point = contact ?? CGPoint(x: rect.minX + rect.width * 0.6, y: rect.midY)
    guard let layout = layout(at: point), layout.bounds.height <= layout.viewport.height + 1,
      noBar(layout.scroll, kAXVerticalScrollBarAttribute),
      let source = spreadOrigin(in: layout.document, viewport: layout.viewport),
      let owner = element(source.document, kAXWindowAttribute), CFEqual(owner, window),
      frame(owner) == rect, !Task.isCancelled
    else { return nil }
    if contact != nil {
      let handles = pageHandles(source.document, source.index, source.pages.count)
      guard Self.samePages(source.pages, handles), !Task.isCancelled else { return nil }
    }
    let selection = self.selection(in: source).map { source.index + $0 }
    return .init(pid: pid, frame: rect, point: point, selection: selection)
  }

  private struct Track {
    let document: AXUIElement
    let bar: AXUIElement
    let size: CGSize
    let start: Double
    let backward: Double
    let forward: Double
  }

  private var track: Track?

  private func noBar(_ scroll: AXUIElement, _ attribute: String) -> Bool {
    var bar: CFTypeRef?
    let status = AXUIElementCopyAttributeValue(scroll, attribute as CFString, &bar)
    return status == .noValue || status == .attributeUnsupported
      || (status == .success && bar == nil)
  }

  private func layout(at point: CGPoint)
    -> (document: AXUIElement, scroll: AXUIElement, bounds: CGRect, viewport: CGRect)?
  {
    guard let (document, live) = document(at: point) else { return nil }
    AXUIElementSetMessagingTimeout(live.scroll, 0.06)
    let keys = [kAXRoleAttribute, kAXPositionAttribute, kAXSizeAttribute]
    var fields: CFArray?
    guard
      AXUIElementCopyMultipleAttributeValues(live.scroll, keys as CFArray, [], &fields)
        == .success, let viewport = Self.viewport(from: fields),
      Self.fits(document: live.bounds, viewport: viewport, at: point),
      noBar(live.scroll, kAXHorizontalScrollBarAttribute)
    else { return nil }
    return (document, live.scroll, live.bounds, viewport)
  }

  nonisolated static func viewport(from fields: CFArray?) -> CGRect? {
    guard let values = fields as? [CFTypeRef], values.count == 3,
      values[0] as? String == kAXScrollAreaRole
    else { return nil }
    return frame(from: [values[1], values[2]] as CFArray)
  }

  private func navigation(at point: CGPoint) -> PreviewNavigation {
    guard let (document, scroll, bounds, viewport) = layout(at: point) else { return .scroll }
    // vx-bot/NOTE: Single Page and Two Pages may also have a vertical bar.
    // Only stacked pages have a continuous range to track.
    let range = bounds.height - viewport.height
    if range <= 1 {
      guard noBar(scroll, kAXVerticalScrollBarAttribute)
      else { return pageFrame(document, 0) == nil ? .scroll : .page }
      if let spread = spreadNavigation(in: document, viewport: viewport) { return spread }
      return pageFrame(document, 0) == nil ? .scroll : .fittedPage
    }
    guard let first = pageFrame(document, 0) else { return .scroll }
    guard let second = pageFrame(document, 1), second.minY >= first.maxY - 1,
      let vertical = element(scroll, kAXVerticalScrollBarAttribute)
    else { return .page }
    AXUIElementSetMessagingTimeout(vertical, 0.06)
    var writable: DarwinBoolean = false
    guard
      AXUIElementIsAttributeSettable(vertical, kAXValueAttribute as CFString, &writable)
        == .success,
      writable.boolValue, let origin = value(vertical, kAXValueAttribute) as? Double,
      (0...1).contains(origin),
      let count = pageCount(document)
    else { return .page }

    // Locate the visible page without fetching all pages in a large PDF.
    var lower = 0
    var upper = count
    var current = first
    while lower + 1 < upper {
      let mid = (lower + upper) / 2
      guard !Task.isCancelled, let candidate = pageFrame(document, mid) else { return .page }
      if candidate.minY > viewport.midY {
        upper = mid
      } else {
        lower = mid
        current = candidate
      }
    }
    let prior = lower > 0 ? pageFrame(document, lower - 1) : nil
    let next = upper < count ? pageFrame(document, upper) : nil
    guard (lower == 0 || prior != nil) && (upper == count || next != nil) else { return .page }
    let backward = (current.minY - (prior ?? current).minY) / range
    let forward = ((next ?? current).minY - current.minY) / range
    track = Track(
      document: document, bar: vertical, size: bounds.size, start: origin,
      backward: backward, forward: forward)
    return .continuous { progress in await self.seek(progress) }
  }

  struct SpreadTarget {
    let page: AXUIElement
    let counter: AXUIElement?

    // vx-bot/NOTE: A turn can replace Preview's page handles. Only probe a
    // fresh partner when the entire intended spread is still visible.
    func visibleCounter(in pair: [AXUIElement]) -> AXUIElement? {
      guard pair.count == 2, let counter, !CFEqual(page, counter),
        pair.contains(where: { CFEqual($0, page) })
      else { return nil }
      return pair.first { CFEqual($0, counter) }
    }

    // vx-bot/NOTE: A missing partner must not be mistaken for a turn
    // whose first page already has the intended counter.
    static func adjacent(
      far: Int, selected: Int, read: (Int, Int) -> [AXUIElement]
    ) -> Self? {
      let first = min(far, selected)
      guard first >= 0, max(far, selected) - first <= 1 else { return nil }
      let count = far == selected ? 1 : 2
      let pages = read(first, count)
      guard pages.count == count else { return nil }
      let page = pages[far - first]
      if count == 1 { return Self(page: page, counter: nil) }
      let partner = pages[selected - first]
      guard !CFEqual(page, partner) else { return nil }
      return Self(page: page, counter: partner)
    }
  }

  private struct Spread {
    let document: AXUIElement
    let viewport: CGRect
    let origin: [AXUIElement]
    let selectedOffset: Int
    let previous: SpreadTarget?
    let next: SpreadTarget?
    var shown: PreviewSwipe.Direction?

    func target(_ side: PreviewSwipe.Direction?) -> SpreadTarget? {
      switch side {
      case .next: next
      case .previous: previous
      case nil: nil
      }
    }

    var marker: AXUIElement { target(shown)?.page ?? origin[selectedOffset] }
  }

  private struct SpreadOrigin {
    let document: AXUIElement
    let viewport: CGRect
    let pages: [AXUIElement]
    let index: Int
    let count: Int
    let first: String
    let second: String?
  }

  private var initialPair: SpreadOrigin?
  private var spread: Spread?

  nonisolated static func samePages(_ expected: [AXUIElement], _ actual: [AXUIElement]) -> Bool {
    !expected.isEmpty && expected.count == actual.count
      && zip(expected, actual).allSatisfy { CFEqual($0, $1) }
  }

  private func visiblePages(_ document: AXUIElement) -> [AXUIElement] {
    var pages: CFArray?
    guard
      AXUIElementCopyAttributeValues(
        document, kAXVisibleChildrenAttribute as CFString, 0, 3, &pages) == .success
    else { return [] }
    return pages as? [AXUIElement] ?? []
  }

  // vx-bot/NOTE: On image-heavy spreads Preview can show blank paper on
  // the far side while it paints the near page. Request the far page in
  // the direction of travel once, including a lone cover or final page.
  nonisolated static func spreadTargets(
    visible: Range<Int>, count: Int, committed: PreviewSwipe.Direction? = nil
  ) -> (previous: Int?, next: Int?) {
    let before = visible.lowerBound
    let after = visible.upperBound
    let previous = committed != .next && before > 0 ? max(0, before - 2) : nil
    let next = committed != .previous && after < count ? min(count - 1, after + 1) : nil
    return (previous, next)
  }

  // vx-bot/NOTE: Undo travels in the opposite direction. The first page
  // to paint can differ from the original selection on a two-page spread.
  nonisolated static func restoration(
    from side: PreviewSwipe.Direction, selectedOffset: Int, count: Int
  ) -> (page: Int, counter: Int?) {
    let far = side == .next ? 0 : count - 1
    return (far, far == selectedOffset ? nil : selectedOffset)
  }

  // vx-bot/NOTE: Either member of a pair can be current. Preview exposes
  // localized page labels and includes the current one after the filename.
  // A missing or stale counter is distinct from a positive left-page match.
  nonisolated static func selectedOffset(
    title: String, first: String, second: String, total: Int
  ) -> Int? {
    // A document name can itself contain the separator and a page label.
    guard !title.lowercased().hasSuffix(".pdf"), !first.isEmpty, !second.isEmpty, first != second
    else { return nil }
    let separator = title.range(of: " – ", options: .backwards)
    let counter = title[(separator?.upperBound ?? title.startIndex)...]

    // Preview and PDFKit can use different words, spacing or direction marks.
    // In “24/25페이지” the only complete page label describes the total.
    let fields = counter.split { !$0.isNumber }
    if fields.count == 2 {
      guard total > 1, separator != nil || counter.hasPrefix(first) || counter.hasPrefix(second)
      else { return nil }
      func decimal(_ value: Substring) -> [Int]? {
        let digits = value.compactMap(\.wholeNumberValue)
        guard digits.count == value.count, digits.allSatisfy({ (0...9).contains($0) }) else {
          return nil
        }
        return digits
      }
      func parts(_ label: String) -> (prefix: Substring, digits: [Int], suffix: Substring)? {
        let numbers = label.split { !$0.isNumber }
        guard numbers.count == 1, let number = numbers.first, let digits = decimal(number)
        else { return nil }
        return (label[..<number.startIndex], digits, label[number.endIndex...])
      }
      guard let current = decimal(fields[0]),
        decimal(fields[1]) == String(total).compactMap(\.wholeNumberValue),
        let a = parts(first), let b = parts(second),
        a.prefix == b.prefix, a.suffix == b.suffix, a.digits != b.digits
      else { return nil }
      // Two complete labels describe a pair, not a unique selection.
      if !a.prefix.isEmpty || !a.suffix.isEmpty, counter.contains(first), counter.contains(second) {
        return nil
      }
      if current == a.digits { return 0 }
      if current == b.digits { return 1 }
      return nil
    }

    guard fields.count < 2 else { return nil }
    func match(_ label: String) -> Range<String.Index>? {
      guard let range = counter.range(of: label, options: .backwards) else { return nil }
      // A stale counter can share a numeric or Roman-numeral prefix
      // with a member of the visible pair.
      if label.last?.isNumber == true, counter[range.upperBound...].first?.isNumber == true {
        return nil
      }
      if label.last?.isLetter == true, counter[range.upperBound...].first?.isLetter == true {
        return nil
      }
      guard !counter[..<range.lowerBound].contains(where: \.isNumber) else { return nil }
      return range
    }
    switch (match(first), match(second)) {
    case (.some, nil): return 0
    case (nil, .some): return 1
    default: return nil
    }
  }

  // Read each visible page’s geometry and localized label in one Accessibility call.
  // Re-querying them individually during rendering can cross a layout change.
  struct SpreadPage {
    let index: Int
    let frame: CGRect
    let label: String

    init?(_ attributes: CFArray?) {
      guard let values = attributes as? [CFTypeRef], values.count == 5,
        values[0] as? String == "AXPage", let index = values[1] as? Int, index >= 0,
        let frame = PreviewPage.frame(from: [values[2], values[3]] as CFArray)
      else { return nil }
      self.index = index
      self.frame = frame
      label = (values[4] as? NSAttributedString)?.string ?? (values[4] as? String) ?? ""
    }
  }

  private func spreadPage(_ page: AXUIElement) -> SpreadPage? {
    AXUIElementSetMessagingTimeout(page, 0.06)
    let keys =
      [
        kAXRoleAttribute, "AXPageIndex", kAXPositionAttribute, kAXSizeAttribute,
        "AXPageIndexDescription",
      ] as CFArray
    var fields: CFArray?
    guard AXUIElementCopyMultipleAttributeValues(page, keys, [], &fields) == .success
    else { return nil }
    return SpreadPage(fields)
  }

  nonisolated static func counterIndex(
    from selected: Int, toward direction: PreviewSwipe.Direction, count: Int
  ) -> Int {
    direction == .next ? min(count - 1, selected + 2) : max(0, selected - 2)
  }

  // Preview exposes a page index and a Show action for each PDF page.
  // Resolve only the adjacent spreads, even in very large documents.
  private func spreadOrigin(in document: AXUIElement, viewport: CGRect) -> SpreadOrigin? {
    let visible = visiblePages(document)
    guard let origin = visible.first, visible.count <= 2,
      let first = spreadPage(origin), let count = pageCount(document),
      first.index < count
    else { return nil }
    let index = first.index
    let left: CGRect
    let right: CGRect
    let secondLabel: String?
    if visible.count == 2 {
      guard index + 1 < count, let second = spreadPage(visible[1]), second.index == index + 1
      else { return nil }
      left = first.frame
      right = second.frame
      secondLabel = second.label
    } else {
      secondLabel = nil
      // Verify a neighboring pair before treating a lone page as a cover.
      let pair = index == 0 ? 1 : index - 2
      guard index == 0 || index == count - 1, pair >= 0, pair + 1 < count,
        let a = pageFrame(document, pair), let b = pageFrame(document, pair + 1)
      else { return nil }
      left = a
      right = b
    }
    guard !left.isEmpty, !right.isEmpty,
      abs(left.midX - right.midX) >= min(left.width, right.width) / 2,
      left.minY < right.maxY, right.minY < left.maxY
    else { return nil }
    return SpreadOrigin(
      document: document, viewport: viewport, pages: visible, index: index, count: count,
      first: first.label, second: secondLabel)
  }

  private func spreadNavigation(in document: AXUIElement, viewport: CGRect)
    -> PreviewNavigation?
  {
    guard let source = spreadOrigin(in: document, viewport: viewport) else { return nil }
    // The layout is a spread. If Preview changed either page during the
    // reads, skip this gesture instead of sending a discrete swipe on lift.
    let handles = pageHandles(document, source.index, source.pages.count)
    guard Self.samePages(source.pages, handles)
    else { return .spread { _, _ in false } }
    // Only the current pair is needed to stage a fitted window. Resolving
    // both adjacent spreads here can exhaust the deadline before a frame
    // is shown, even when the user never reaches the turn threshold.
    initialPair = source
    let window =
      PreviewTransition.enabled
      ? element(document, kAXWindowAttribute).flatMap { frame($0) } : nil
    return .spread(window: window) { direction, lift in
      // Freeze this decision on the input actor. A swipe that lifts during
      // the AX reads can still have reversed since this request was made.
      let committed = lift?.time == nil ? nil : direction
      return await self.showSpread(direction, committed: committed, lift: lift)
    }
  }

  private func selection(in source: SpreadOrigin) -> Int? {
    guard let second = source.second else { return 0 }
    guard let owner = element(source.document, kAXWindowAttribute),
      let title = value(owner, kAXTitleAttribute) as? String
    else { return nil }
    return Self.selectedOffset(
      title: title, first: source.first, second: second, total: source.count)
  }

  private func prepareSpread(
    _ source: SpreadOrigin, offset: Int, committed: PreviewSwipe.Direction?
  ) -> Spread {
    let document = source.document
    let index = source.index
    let count = source.count
    // A completed swipe only needs one adjacent spread. Avoid querying
    // the opposite pages while the release deadline is running.
    let targets = Self.spreadTargets(
      visible: index..<(index + source.pages.count), count: count, committed: committed)
    func target(_ far: Int?, toward direction: PreviewSwipe.Direction) -> SpreadTarget? {
      guard let far else { return nil }
      let desired = Self.counterIndex(from: index + offset, toward: direction, count: count)
      return SpreadTarget.adjacent(far: far, selected: desired) { first, length in
        let candidates = pageHandles(document, first, length)
        for (i, page) in candidates.enumerated() {
          AXUIElementSetMessagingTimeout(page, 0.06)
          var fields: CFArray?
          let keys = [kAXRoleAttribute, "AXPageIndex"] as CFArray
          guard AXUIElementCopyMultipleAttributeValues(page, keys, [], &fields) == .success,
            Self.matchesPage(fields, index: first + i)
          else { return [] }
        }
        return candidates
      }
    }
    let previous = target(targets.previous, toward: .previous)
    let next = target(targets.next, toward: .next)
    // Stay on the verified spread path. An incomplete side can sit out
    // this gesture without falling back to a discrete swipe on release.
    return Spread(
      document: document, viewport: source.viewport, origin: source.pages, selectedOffset: offset,
      previous: previous, next: next)
  }

  // Ask Preview for the owner, scroll area and current document bounds in
  // one request. The viewport and visible pair still need fresh checks.
  struct SpreadDocument {
    let scroll: AXUIElement
    let bounds: CGRect

    init?(_ attributes: CFArray?, window: AXUIElement) {
      guard let values = attributes as? [CFTypeRef], values.count == 4,
        CFGetTypeID(values[0]) == AXUIElementGetTypeID(), CFEqual(values[0], window),
        CFGetTypeID(values[1]) == AXUIElementGetTypeID(),
        let bounds = PreviewPage.frame(from: [values[2], values[3]] as CFArray)
      else { return nil }
      scroll = values[1] as! AXUIElement
      self.bounds = bounds
    }
  }

  private func showSpread(
    _ direction: PreviewSwipe.Direction?, committed: PreviewSwipe.Direction?, lift: PreviewLift?
  ) -> Bool {
    // Preview can settle on the other member of the same pair while the
    // fingers move. Confirm once at the threshold, then freeze the selection
    // so a reversal always restores the committed starting page.
    if let source = initialPair {
      initialPair = nil
      guard !Task.isCancelled, let offset = selection(in: source),
        pageCount(source.document) == source.count, !Task.isCancelled
      else { return false }
      spread = prepareSpread(source, offset: offset, committed: committed)
    }
    guard !Task.isCancelled, let spread else { return false }
    // The pointer may now be over a margin if the new spread is narrower.
    let document = spread.document
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.06)
    guard let window = element(app, kAXFocusedWindowAttribute),
      let live = readDocument(document, in: window)
    else { return false }
    AXUIElementSetMessagingTimeout(live.scroll, 0.06)
    guard frame(live.scroll) == spread.viewport,
      live.bounds.width <= spread.viewport.width + 1,
      live.bounds.height <= spread.viewport.height + 1
    else { return false }
    let current = visiblePages(document)
    if spread.shown == nil {
      guard Self.samePages(spread.origin, current) else { return false }
    } else {
      guard current.contains(where: { CFEqual($0, spread.marker) }) else { return false }
    }
    let requested = spread.target(direction)
    let side = requested == nil ? nil : direction
    guard side != spread.shown else { return true }
    let destination: SpreadTarget
    if let requested {
      destination = requested
    } else if let shown = spread.shown {
      let restore = Self.restoration(
        from: shown, selectedOffset: spread.selectedOffset, count: spread.origin.count)
      destination = SpreadTarget(
        page: spread.origin[restore.page], counter: restore.counter.map { spread.origin[$0] })
    } else {
      return true
    }
    let target = destination.page
    guard reveal(target, lift: lift) else { return false }
    self.spread?.shown = side

    // vx-bot/NOTE: Preview can still be decoding the scan when the Show
    // action returns. Give the visibility check the same timeout as Show.
    guard destination.counter != nil, !Task.isCancelled else { return true }
    AXUIElementSetMessagingTimeout(document, Self.renderTimeout)
    defer { AXUIElementSetMessagingTimeout(document, 0.06) }
    AXUIElementSetMessagingTimeout(app, Self.renderTimeout)
    let pair = visiblePages(document)
    guard !Task.isCancelled, let partner = destination.visibleCounter(in: pair) else { return true }
    AXUIElementSetMessagingTimeout(partner, 0.06)
    let selection = counterSelection(in: partner)
    guard !Task.isCancelled, let focused = element(app, kAXFocusedWindowAttribute),
      CFEqual(focused, window)
    else { return true }
    _ = reveal(selection, lift: nil)
    return true
  }

  // vx-bot/NOTE: Showing the already visible partner as a whole page can
  // make Preview redraw it before updating the counter. Inspect the content
  // group only after the turn so offscreen pages need no extra work.
  private func counterSelection(in page: AXUIElement) -> AXUIElement {
    var children: CFArray?
    guard
      AXUIElementCopyAttributeValues(
        page, kAXChildrenAttribute as CFString, 0, 2, &children
      ) == .success, let items = children as? [AXUIElement], items.count == 1,
      let group = items.first
    else { return page }
    AXUIElementSetMessagingTimeout(group, 0.06)
    let keys = [kAXRoleAttribute, kAXParentAttribute, kAXSizeAttribute] as CFArray
    var attributes: CFArray?
    var names: CFArray?
    guard !Task.isCancelled,
      AXUIElementCopyMultipleAttributeValues(group, keys, [], &attributes) == .success,
      !Task.isCancelled, Self.isCounterGroup(attributes, in: page),
      AXUIElementCopyActionNames(group, &names) == .success,
      (names as? [String])?.contains(NSAccessibility.Action.scrollToVisibleAction.rawValue) == true
    else { return page }
    return group
  }

  // vx-bot/NOTE: Preview reports success for Show on visible text without
  // selecting its page. Only an empty group can stand in for the page.
  nonisolated static func isCounterGroup(_ attributes: CFArray?, in page: AXUIElement) -> Bool {
    var size = CGSize.zero
    guard let fields = attributes as? [CFTypeRef], fields.count == 3,
      fields[0] as? String == kAXGroupRole,
      CFGetTypeID(fields[1]) == AXUIElementGetTypeID(), CFEqual(fields[1], page),
      CFGetTypeID(fields[2]) == AXValueGetTypeID(),
      AXValueGetValue(fields[2] as! AXValue, .cgSize, &size)
    else { return false }
    return size == .zero
  }

  static let renderTimeout: Float = 0.45

  private func reveal(_ page: AXUIElement, lift: PreviewLift?) -> Bool {
    guard !Task.isCancelled else { return false }
    AXUIElementSetMessagingTimeout(page, Self.renderTimeout)
    // Destination lookup can outlast the remaining budget. Counter
    // alignment and rollback finish a turn that was already accepted.
    guard !Task.isCancelled, lift?.allowsTurn(at: .now) != false else { return false }
    return AXUIElementPerformAction(
      page, NSAccessibility.Action.scrollToVisibleAction.rawValue as CFString) == .success
  }

  private func seek(_ progress: Double) -> Bool {
    guard !Task.isCancelled, let track,
      let size = size(track.document), abs(size.width - track.size.width) < 1,
      abs(size.height - track.size.height) < 1
    else { return false }
    let stride = progress < 0 ? track.backward : track.forward
    let position = max(0, min(1, track.start + progress * stride))
    return AXUIElementSetAttributeValue(
      track.bar, kAXValueAttribute as CFString,
      NSNumber(value: position)) == .success
  }

  private func pageCount(_ document: AXUIElement) -> Int? {
    var count = 0
    guard
      AXUIElementGetAttributeValueCount(document, kAXChildrenAttribute as CFString, &count)
        == .success
    else { return nil }
    return count
  }

  private func pageFrame(_ document: AXUIElement, _ index: Int) -> CGRect? {
    guard let page = page(document, index) else { return nil }
    return frame(page)
  }

  private func page(_ document: AXUIElement, _ index: Int) -> AXUIElement? {
    guard let page = pageHandles(document, index, 1).first else { return nil }
    AXUIElementSetMessagingTimeout(page, 0.06)
    return value(page, kAXRoleAttribute) as? String == "AXPage" ? page : nil
  }

  nonisolated static func matchesPage(_ fields: CFArray?, index: Int) -> Bool {
    guard let values = fields as? [CFTypeRef], values.count == 2 else { return false }
    return values[0] as? String == "AXPage" && values[1] as? Int == index
  }

  private func pageHandles(_ document: AXUIElement, _ start: Int, _ length: Int) -> [AXUIElement] {
    var children: CFArray?
    guard
      AXUIElementCopyAttributeValues(
        document, kAXChildrenAttribute as CFString, start, length, &children
      ) == .success, let pages = children as? [AXUIElement], pages.count == length
    else { return [] }
    return pages
  }

  private func element(_ item: AXUIElement, _ attribute: String) -> AXUIElement? {
    guard let v = value(item, attribute), CFGetTypeID(v) == AXUIElementGetTypeID() else {
      return nil
    }
    return (v as! AXUIElement)
  }

  // Read the same live geometry during hit testing and again before Show.
  // Never reuse a layout from the previous contact or a background probe.
  private func readDocument(_ item: AXUIElement, in window: AXUIElement) -> SpreadDocument? {
    let keys = [kAXWindowAttribute, kAXParentAttribute, kAXPositionAttribute, kAXSizeAttribute]
    var attributes: CFArray?
    guard AXUIElementCopyMultipleAttributeValues(item, keys as CFArray, [], &attributes) == .success
    else { return nil }
    return SpreadDocument(attributes, window: window)
  }

  // vx-bot/NOTE: The thumbnail sidebar can own keyboard focus while the
  // pointer is over the page. Resolve the hit without clicking or changing focus.
  private func document(at point: CGPoint) -> (AXUIElement, SpreadDocument)? {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.06)
    guard let window = element(app, kAXFocusedWindowAttribute) else { return nil }
    var hit: AXUIElement?
    guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit) == .success
    else { return nil }
    let keys = [kAXSubroleAttribute, kAXParentAttribute] as CFArray
    for _ in 0..<10 {
      guard let current = hit, !Task.isCancelled, !CFEqual(current, window) else { return nil }
      AXUIElementSetMessagingTimeout(current, 0.06)
      var attributes: CFArray?
      guard AXUIElementCopyMultipleAttributeValues(current, keys, [], &attributes) == .success,
        let values = attributes as? [CFTypeRef], values.count == 2
      else { return nil }
      if values[0] as? String == "AXSharedDocumentContainer" {
        guard let live = readDocument(current, in: window) else { return nil }
        return (current, live)
      }
      guard CFGetTypeID(values[1]) == AXUIElementGetTypeID() else { return nil }
      hit = (values[1] as! AXUIElement)
    }
    return nil
  }

  private func frame(_ item: AXUIElement) -> CGRect? {
    let keys = [kAXPositionAttribute, kAXSizeAttribute] as CFArray
    var attributes: CFArray?
    guard AXUIElementCopyMultipleAttributeValues(item, keys, [], &attributes) == .success else {
      return nil
    }
    return Self.frame(from: attributes)
  }

  nonisolated static func frame(from attributes: CFArray?) -> CGRect? {
    var origin = CGPoint.zero
    var size = CGSize.zero
    guard let fields = attributes as? [CFTypeRef], fields.count == 2,
      CFGetTypeID(fields[0]) == AXValueGetTypeID(),
      CFGetTypeID(fields[1]) == AXValueGetTypeID(),
      AXValueGetValue(fields[0] as! AXValue, .cgPoint, &origin),
      AXValueGetValue(fields[1] as! AXValue, .cgSize, &size),
      origin.x.isFinite, origin.y.isFinite, size.width.isFinite, size.height.isFinite,
      size.width > 0, size.height > 0
    else { return nil }
    return CGRect(origin: origin, size: size)
  }

  private func size(_ item: AXUIElement) -> CGSize? {
    var size = CGSize.zero
    guard let raw = value(item, kAXSizeAttribute), CFGetTypeID(raw) == AXValueGetTypeID(),
      AXValueGetValue(raw as! AXValue, .cgSize, &size)
    else { return nil }
    return size
  }

  private func measure() -> (AXUIElement, CGSize)? {
    guard let (_, page) = focusedPDF(), let size = size(page) else { return nil }
    return (page, size)
  }

  private func focusedPDF() -> (AXUIElement, AXUIElement)? {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.085)
    guard let focus = value(app, kAXFocusedUIElementAttribute),
      CFGetTypeID(focus) == AXUIElementGetTypeID()
    else { return nil }
    let document = focus as! AXUIElement
    AXUIElementSetMessagingTimeout(document, 0.085)
    guard value(document, kAXSubroleAttribute) as? String == "AXSharedDocumentContainer" else {
      return nil
    }
    var pages: CFArray?
    guard
      AXUIElementCopyAttributeValues(document, kAXChildrenAttribute as CFString, 0, 1, &pages)
        == .success,
      let page = (pages as? [AXUIElement])?.first
    else { return nil }
    AXUIElementSetMessagingTimeout(page, 0.085)
    guard value(page, kAXRoleAttribute) as? String == "AXPage" else { return nil }
    return (document, page)
  }

  private func value(_ item: AXUIElement, _ attribute: String) -> CFTypeRef? {
    var result: CFTypeRef?
    guard AXUIElementCopyAttributeValue(item, attribute as CFString, &result) == .success else {
      return nil
    }
    return result
  }
}
