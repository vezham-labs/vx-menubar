import AppKit
@preconcurrency import ScreenCaptureKit
import VideoToolbox

// Only the latest complete, window-specific surface is retained. Never
// copy frames into Swift arrays or keep any file or network representation.
final class PreviewFrames: NSObject, SCStreamOutput, @unchecked Sendable {
  private let lock = NSLock()
  private var latest: CVPixelBuffer?
  private var still: CGImage?
  private var accepting = true
  private var since: UInt64 = 0

  func stream(
    _ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer,
    of type: SCStreamOutputType
  ) {
    guard type == .screen,
      let info =
        (CMSampleBufferGetSampleAttachmentsArray(
          buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
      let tick = info[.displayTime] as? UInt64,
      let status = info[.status] as? Int
    else { return }
    lock.withLock {
      guard accepting, tick >= since, status != SCFrameStatus.idle.rawValue else { return }
      still = nil
      latest = status == SCFrameStatus.complete.rawValue ? buffer.imageBuffer : nil
    }
  }

  func discard(stop: Bool) {
    lock.withLock {
      latest = nil
      still = nil
      since = mach_absolute_time()
      if stop { accepting = false }
    }
  }

  var needsFrame: Bool { lock.withLock { accepting && latest == nil && still == nil } }

  func supplyIfEmpty(_ image: CGImage) {
    lock.withLock {
      if accepting, latest == nil, still == nil { still = image }
    }
  }

  func image() -> CGImage? {
    let (current, replacement) = lock.withLock { (latest, still) }
    guard let pixel = current else { return replacement }
    var img: CGImage?
    guard VTCreateCGImageFromCVPixelBuffer(pixel, options: nil, imageOut: &img) == noErr else {
      return nil
    }
    return lock.withLock { accepting && latest === pixel ? img : nil }
  }
}

@MainActor
protocol PreviewTransitioning: AnyObject {
  var isEnabled: Bool { get }
  func locate(pid: pid_t, at point: CGPoint)
  func prepare(_ target: PreviewTransition.Target)
  func stageReady(pid: pid_t, at point: CGPoint) -> Bool
  func preload(_ target: PreviewTransition.Target) async
  func discardPreload()
  func present(_ target: PreviewTransition.Target, wait: Duration) async -> Int?
  func finish(_ token: Int)
  func cancel()
}

// Only the receiving Mac can opt into a snapshot of its own foreground
// Preview window. Nothing here needs the file URL, PDF text or Link transport.
@MainActor
final class PreviewTransition: PreviewTransitioning {
  var isEnabled: Bool { Self.enabled }
  nonisolated static let key = "panel.link.previewTransition"
  nonisolated static let readyKey = "panel.link.previewFrameReady"
  nonisolated static var enabled: Bool { UserDefaults.standard.bool(forKey: key) }

  struct Target: Equatable {
    let pid: pid_t
    let frame: CGRect
    let point: CGPoint
  }

  struct Layout {
    let local: CGRect
    let window: CGRect
    let width: Int
    let height: Int

    init?(target: Target, screen: CGRect, primaryHeight: CGFloat, scale: CGFloat) {
      let rect = target.frame
      let bounds = CGRect(
        x: screen.minX, y: primaryHeight - screen.maxY,
        width: screen.width, height: screen.height)
      guard target.pid > 1, rect == rect.integral, !rect.isEmpty,
        rect.contains(target.point), bounds.contains(rect), (1...3).contains(scale),
        rect.width * rect.height * scale * scale <= 16_000_000
      else { return nil }
      local = rect.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
      window = CGRect(
        x: rect.minX, y: primaryHeight - rect.maxY,
        width: rect.width, height: rect.height)
      width = Int(rect.width * scale)
      height = Int(rect.height * scale)
    }
  }

  private struct Feed {
    let window: CGWindowID
    let pid: pid_t
    let frame: CGRect
    let layout: Layout
    let frames: PreviewFrames
    let stream: SCStream
    let filter: SCContentFilter
  }

  private struct Candidate {
    let pid: pid_t
    let window: SCWindow
    let display: SCDisplay
  }

  private var pending: Task<Candidate?, Never>?
  private var search: (pid_t, CGPoint)?
  private var listingExpiry: Task<Void, Never>?
  private var feed: Feed?
  private var expiry: Task<Void, Never>?
  private var setup: Task<Void, Never>?
  private var watchdog: Task<Void, Never>?
  private var refresh: Task<Void, Never>?
  private var settle: Task<Void, Never>?
  private var generation = 0
  private var preloaded = false
  private var showing: Target?
  private var preparing: Target?

  private lazy var panel: NSPanel = {
    let w = NSPanel(
      contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    w.isOpaque = false
    w.backgroundColor = .clear
    w.hasShadow = false
    w.hidesOnDeactivate = false
    w.ignoresMouseEvents = true
    w.becomesKeyOnlyIfNeeded = true
    w.animationBehavior = .none
    w.collectionBehavior = [.transient, .ignoresCycle]
    let image = NSImageView()
    image.imageScaling = .scaleNone
    image.setAccessibilityElement(false)
    w.contentView = image
    return w
  }()

  private static func top(_ t: Target) -> CGWindowID? {
    guard PreviewPage.active == t.pid, let first = NSScreen.screens.first else { return nil }
    let p = CGPoint(x: t.point.x, y: first.frame.maxY - t.point.y)
    return CGWindowID(exactly: NSWindow.windowNumber(at: p, belowWindowWithWindowNumber: 0))
  }

  private static func matches(_ t: Target, id: CGWindowID) -> Bool {
    guard PreviewPage.active == t.pid,
      let details = CGWindowListCopyWindowInfo(
        .optionIncludingWindow, id) as? [[String: Any]],
      let row = details.first, row[kCGWindowNumber as String] as? CGWindowID == id,
      row[kCGWindowOwnerPID as String] as? pid_t == t.pid,
      row[kCGWindowLayer as String] as? Int == 0,
      row[kCGWindowIsOnscreen as String] as? Bool == true,
      let bounds = row[kCGWindowBounds as String] as? NSDictionary
    else { return false }
    return CGRect(dictionaryRepresentation: bounds) == t.frame
  }

  // Limit the lookup to one window at the requested point.
  // Do not start a stream until the fitted spread and focus are confirmed.
  func locate(pid: pid_t, at point: CGPoint) {
    guard Self.enabled, feed == nil, preparing == nil, PreviewPage.active == pid else { return }
    if let search, search.0 == pid, search.1 == point { return }
    clearListing()
    search = (pid, point)
    pending = Task {
      guard let first = NSScreen.screens.first else { return nil }
      let spot = CGPoint(x: point.x, y: first.frame.maxY - point.y)
      guard
        let id = CGWindowID(
          exactly: NSWindow.windowNumber(at: spot, belowWindowWithWindowNumber: 0)),
        let content = await Self.listing(),
        !Task.isCancelled, PreviewPage.active == pid,
        let w = content.windows.first(where: { $0.windowID == id }),
        w.owningApplication?.processID == pid, w.windowLayer == 0,
        let display = content.displays.first(where: { $0.frame.contains(w.frame) })
      else { return nil }
      return Candidate(pid: pid, window: w, display: display)
    }
    listingExpiry = Task { [weak self] in
      do { try await Task.sleep(for: .milliseconds(550)) } catch { return }
      guard !Task.isCancelled else { return }
      self?.clearListing()
    }
  }

  @concurrent private static func listing() async -> SCShareableContent? {
    guard CGPreflightScreenCaptureAccess(), !Task.isCancelled else { return nil }
    return try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
  }

  private func clearListing() {
    pending?.cancel()
    listingExpiry?.cancel()
    search = nil
    pending = nil
    listingExpiry = nil
  }

  // Pointer and standby probes can hit different points in the same window.
  func prepare(_ t: Target) {
    guard Self.enabled, !Task.isCancelled, showing == nil, preparing != t else { return }
    guard let id = Self.top(t), id != 0, Self.matches(t, id: id) else {
      cancel()
      return
    }
    if let feed, feed.window == id, feed.pid == t.pid, feed.frame == t.frame {
      armExpiry(for: t, id: id)
      return
    }
    if let preparing, preparing.pid == t.pid, preparing.frame == t.frame,
      Self.top(preparing) == id
    {
      return
    }
    if feed != nil || preparing != nil { cancel() }
    locate(pid: t.pid, at: t.point)
    preparing = t
    setup = Task { [weak self] in
      guard let self else { return }
      defer {
        if !Task.isCancelled {
          self.preparing = nil
          self.setup = nil
          self.clearListing()
        }
      }
      guard let candidate = await self.pending?.value, !Task.isCancelled, Self.enabled,
        let first = NSScreen.screens.first,
        candidate.pid == t.pid, candidate.window.windowID == id, candidate.window.frame == t.frame,
        Self.top(t) == id, Self.matches(t, id: id),
        let screen = NSScreen.screens.first(where: {
          ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
            == candidate.display.displayID
        }),
        let layout = Layout(
          target: t, screen: screen.frame, primaryHeight: first.frame.maxY,
          scale: screen.backingScaleFactor)
      else { return }
      // Use the display's color space, limiting the filter AND crop to
      // the exact Preview window. Never capture a whole display.
      let filter = SCContentFilter(display: candidate.display, including: [candidate.window])
      let config = SCStreamConfiguration()
      config.width = layout.width
      config.height = layout.height
      config.showsCursor = false
      config.ignoreShadowsDisplay = true
      config.sourceRect = layout.local
      config.includeChildWindows = false
      config.capturesAudio = false
      config.queueDepth = 3
      config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
      config.pixelFormat = kCVPixelFormatType_32BGRA
      let output = PreviewFrames()
      let stream = SCStream(filter: filter, configuration: config, delegate: nil)
      do {
        try stream.addStreamOutput(
          output, type: .screen,
          sampleHandlerQueue:
            DispatchQueue(label: "app.vezham.panel.preview-turn", qos: .userInitiated))
      } catch { return }
      self.feed = Feed(
        window: id, pid: t.pid, frame: t.frame, layout: layout, frames: output, stream: stream,
        filter: filter)
      self.armExpiry(for: t, id: id)
      do {
        try await stream.startCapture()
        if Task.isCancelled || self.feed?.stream !== stream { try? await stream.stopCapture() }
      } catch {
        if self.feed?.stream === stream { self.cancel() }
      }
    }
  }

  private func armExpiry(for t: Target, id: CGWindowID) {
    expiry?.cancel()
    expiry = Task { [weak self] in
      let end = ContinuousClock.now + .seconds(1.6)
      while !Task.isCancelled {
        do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
        guard !Task.isCancelled, let self else { return }
        if ContinuousClock.now >= end || !Self.enabled || !Self.matches(t, id: id)
          || (self.showing == nil && Self.top(t) != id)
        {
          self.cancel()
          return
        }
      }
    }
  }

  // No new stream or window discovery during the layout probe. Only the active,
  // previously verified window under this pointer can supply an image.
  func stageReady(pid: pid_t, at point: CGPoint) -> Bool {
    guard Self.enabled, showing == nil, let feed, feed.pid == pid,
      feed.frame.contains(point), let image = feed.frames.image()
    else { return false }
    let target = Target(pid: pid, frame: feed.frame, point: point)
    guard let serial = display(image, for: target, feed: feed) else { return false }
    preloaded = true
    scheduleDismissal(serial)
    return true
  }

  // Let an eligible stream that is already starting use the next two
  // capture intervals while the fingers move. Never start a second stream.
  func preload(_ target: Target) async {
    guard showing == nil, feed != nil || preparing != nil,
      let serial = await present(target, wait: .milliseconds(67))
    else { return }
    preloaded = true
    scheduleDismissal(serial)
  }

  func discardPreload() {
    if preloaded { dismiss() }
  }

  // The ordinary AX turn remains available without Screen Recording.
  // Bound the wait and let the caller recheck lift, reversal and expiry.
  func present(_ target: Target, wait: Duration) async -> Int? {
    guard Self.enabled, !Task.isCancelled else { return nil }
    // A staged hold already passed the owner and bounds checks before and
    // after drawing. Recheck the live window under the pointer on lift, but
    // keep the full metadata read off this path. The watchdog still checks
    // bounds, and Show verifies the focused document and fitted viewport.
    if showing == target, settle != nil, panel.isVisible, let feed,
      (preloaded || Self.matches(target, id: feed.window)),
      coversWindow(target, id: feed.window)
    {
      settle?.cancel()
      settle = nil
      preloaded = false
      return generation
    }
    if showing != nil { cancel() }
    guard wait > .zero else { return nil }
    let deadline = ContinuousClock.now + wait
    if feed?.pid != target.pid || feed?.frame != target.frame { prepare(target) }
    // Window lookup and the first image share a single time budget.
    let serial = generation
    while !Task.isCancelled, serial == generation, ContinuousClock.now < deadline {
      if feed == nil, preparing?.pid == target.pid, preparing?.frame == target.frame {
        do { try await Task.sleep(for: .milliseconds(5)) } catch { return nil }
        continue
      }
      guard let feed, feed.pid == target.pid, feed.frame == target.frame else { return nil }
      if let image = feed.frames.image() {
        return display(image, for: target, feed: feed)
      }
      do { try await Task.sleep(for: .milliseconds(5)) } catch { return nil }
    }
    return nil
  }

  private func display(_ image: CGImage, for target: Target, feed: Feed) -> Int? {
    let serial = generation
    guard image.width == feed.layout.width, image.height == feed.layout.height,
      Self.enabled, Self.top(target) == feed.window, Self.matches(target, id: feed.window),
      let view = panel.contentView as? NSImageView
    else {
      cancel()
      return nil
    }
    // A released contact can reach presentation without a warm-up.
    // Renew the stream only after checking this window and its owner.
    armExpiry(for: target, id: feed.window)
    showing = target
    if panel.frame != feed.layout.window {
      panel.setFrame(feed.layout.window, display: false)
    }
    view.image = NSImage(cgImage: image, size: target.frame.size)
    panel.displayIfNeeded()
    panel.order(.above, relativeTo: Int(feed.window))
    panel.display()
    // Recheck immediately after AppKit draws. Sleeping here can queue
    // the release check behind unrelated work on the main actor.
    armWatchdog(for: target, id: feed.window, serial: serial)
    guard !Task.isCancelled, generation == serial, Self.enabled,
      stillInFront(target, id: feed.window)
    else {
      cancel()
      return nil
    }
    return serial
  }

  private func armWatchdog(for target: Target, id: CGWindowID, serial: Int) {
    // Focus changes, a moved window and local clicks must not leave a
    // stale document on screen. Bound the hold even if Preview is busy.
    watchdog?.cancel()
    let shown = ContinuousClock.now
    watchdog = Task { [weak self] in
      while !Task.isCancelled {
        do { try await Task.sleep(for: .milliseconds(45)) } catch { return }
        guard !Task.isCancelled, let self, self.generation == serial else { return }
        guard Self.enabled, self.stillInFront(target, id: id),
          CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseDown)
            > 0.05
        else {
          self.cancel()
          return
        }
        if ContinuousClock.now - shown >= .milliseconds(900) {
          // Release the hold even if Preview is busy. A still-eligible
          // standby stream keeps its normal expiry for the next swipe.
          if UserDefaults.standard.bool(forKey: Self.readyKey) {
            self.feed?.frames.discard(stop: false)
            self.dismiss()
          } else {
            self.cancel()
          }
          return
        }
      }
    }
  }

  private func stillInFront(_ target: Target, id: CGWindowID) -> Bool {
    Self.matches(target, id: id) && coversWindow(target, id: id)
  }

  private func coversWindow(_ target: Target, id: CGWindowID) -> Bool {
    guard let front = Self.top(target) else { return false }
    if front == id { return true }
    guard front == panel.windowNumber, let first = NSScreen.screens.first else { return false }
    let point = CGPoint(x: target.point.x, y: first.frame.maxY - target.point.y)
    return NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: panel.windowNumber) == id
  }

  func finish(_ serial: Int) {
    guard generation == serial else { return }
    feed?.frames.discard(stop: false)
    scheduleDismissal(serial)
  }

  private func scheduleDismissal(_ serial: Int) {
    settle?.cancel()
    // The early hold can span an in-flight layout probe. This bounds
    // unused pixels only. The release deadline still belongs to Contact.
    let delay: Duration = preloaded ? .milliseconds(250) : .milliseconds(95)
    settle = Task { [weak self] in
      do { try await Task.sleep(for: delay) } catch { return }
      // The timer can finish sleeping while AppKit is busy. A turn may
      // have claimed this same window before the timer regains the main actor.
      guard !Task.isCancelled, self?.generation == serial else { return }
      guard let self else { return }
      let finished = self.preloaded ? nil : self.showing
      self.dismiss()
      if let finished { self.refreshIfIdle(finished) }
    }
  }

  // Preview sometimes finishes drawing before the page action returns.
  // After clearing the old spread the stream can then emit only idle
  // samples. Refill that empty slot once, outside the swipe deadline.
  private func refreshIfIdle(_ target: Target) {
    guard let feed, feed.frames.needsFrame, UserDefaults.standard.bool(forKey: Self.readyKey)
    else { return }
    let serial = generation
    refresh = Task { [weak self] in
      @MainActor func eligible() -> Bool {
        !Task.isCancelled && self?.generation == serial && self?.showing == nil
          && self?.feed?.stream === feed.stream && feed.frames.needsFrame
          && Self.enabled && UserDefaults.standard.bool(forKey: Self.readyKey)
          && Self.top(target) == feed.window && Self.matches(target, id: feed.window)
      }
      guard eligible(), let current = await PreviewPage.fittedWindow(pid: target.pid),
        current.frame == target.frame, eligible()
      else { return }
      let config = SCScreenshotConfiguration()
      config.sourceRect = feed.layout.local
      config.width = feed.layout.width
      config.height = feed.layout.height
      config.showsCursor = false
      config.ignoreShadows = true
      config.dynamicRange = .sdr
      config.displayIntent = .local
      guard
        let image = try? await SCScreenshotManager.captureScreenshot(
          contentFilter: feed.filter, configuration: config
        ).sdrImage, image.width == feed.layout.width, image.height == feed.layout.height,
        eligible()
      else { return }
      feed.frames.supplyIfEmpty(image)
    }
  }

  func cancel() {
    clearListing()
    setup?.cancel()
    setup = nil
    preparing = nil
    expiry?.cancel()
    expiry = nil
    if let old = feed {
      feed = nil
      old.frames.discard(stop: true)
      old.stream.stopCapture { _ in }
    }
    dismiss()
  }

  private func dismiss() {
    refresh?.cancel()
    refresh = nil
    preloaded = false
    generation &+= 1
    watchdog?.cancel()
    watchdog = nil
    settle?.cancel()
    settle = nil
    guard showing != nil else { return }
    showing = nil
    panel.orderOut(nil)
    (panel.contentView as? NSImageView)?.image = nil
  }
}
