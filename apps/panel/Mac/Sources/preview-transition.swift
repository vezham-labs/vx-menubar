import AppKit
import CoreMedia
import QuartzCore
@preconcurrency import ScreenCaptureKit
import VideoToolbox

// Only the latest complete, window-specific surface is retained. Never
// copy frames into Swift arrays or keep any file or network representation.
final class PreviewFrames: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
  private let lock = NSLock()
  private var latest: CVPixelBuffer?
  private var still: CGImage?
  private var stillPage: Int?
  private var selection: Int?
  private var accepting = true
  private var retriedStartup = false
  private var since: UInt64 = 0
  private var latestTick: UInt64 = 0

  private let onStop: @MainActor @Sendable (PreviewFrames, any Error) -> Void

  init(onStop: @escaping @MainActor @Sendable (PreviewFrames, any Error) -> Void = { _, _ in }) {
    self.onStop = onStop
    super.init()
  }

  func stream(_ stream: SCStream, didStopWithError error: any Error) {
    stopped(with: error)
  }

  func stopped(with error: any Error) {
    // The delegate can run during conversion. Retire the pixels immediately
    // and notify the owner once, even if startCapture also throws.
    guard discard(stop: true) else { return }
    Task { @MainActor in onStop(self, error) }
  }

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
    guard status != SCFrameStatus.idle.rawValue else { return }
    receive(status == SCFrameStatus.complete.rawValue ? buffer.imageBuffer : nil, at: tick)
  }

  func receive(_ pixel: CVPixelBuffer?, at tick: UInt64) {
    lock.withLock {
      // vx-bot/NOTE: A queued stream callback can predate a recovered still.
      // Order both sources by capture time, including an invalidated surface.
      guard accepting, tick >= since, tick >= latestTick else { return }
      latestTick = tick
      still = nil
      stillPage = nil
      latest = pixel
    }
  }

  private func invalidateLocked() {
    latest = nil
    still = nil
    stillPage = nil
    since = max(since, mach_absolute_time())
  }

  var refillDelay: Duration {
    lock.withLock {
      let now = mach_absolute_time()
      guard since > now else { return .zero }
      return .seconds(CMClockMakeHostTimeFromSystemUnits(since - now).seconds)
    }
  }

  @discardableResult
  func discard(stop: Bool, notBefore: UInt64 = 0) -> Bool {
    lock.withLock {
      guard accepting else { return false }
      invalidateLocked()
      since = max(since, notBefore)
      // The next complete frame can belong to the new spread before
      // the first post-turn selection check runs.
      selection = nil
      if stop { accepting = false }
      return true
    }
  }

  var needsFrame: Bool { lock.withLock { accepting && latest == nil && still == nil } }

  // vx-bot/NOTE: A failed startup still may leave a live stream with only
  // idle updates. The next verified standby poll can retry once per stream,
  // even before a turn or selection change has invalidated any pixels.
  func claimRecovery() -> Bool {
    lock.withLock {
      guard accepting, latest == nil, still == nil else { return false }
      if since != 0 { return true }
      guard selection != nil, !retriedStartup else { return false }
      retriedStartup = true
      return true
    }
  }

  // A selection can change without moving the fitted spread, for example
  // when the user selects the right page. Never hold that old counter.
  func checkSelection(_ page: Int?) {
    lock.withLock {
      guard accepting, let page else { return }
      // vx-bot/NOTE: The selection can change before the first hold, even
      // while its still is in flight. Reject older stream ticks and let
      // the next standby poll refill the slot if the stream stays idle.
      if (selection != nil && selection != page) || (still != nil && stillPage != page) {
        invalidateLocked()
      }
      selection = page
    }
  }

  func supplyIfEmpty(_ image: CGImage, page: Int? = nil, requestedAt: UInt64) {
    lock.withLock {
      // A quick reversal can return to the same page while capture is in flight.
      // Apply the same invalidation boundary as the stream, even if the page matches.
      guard accepting, requestedAt >= since, requestedAt >= latestTick, latest == nil, still == nil
      else { return }
      if let selection, page != selection {
        // An untagged capture can lose the race to the first verified selection.
        if since == 0 { invalidateLocked() }
        return
      }
      latestTick = requestedAt
      still = image
      stillPage = page
    }
  }

  private static func convert(_ pixel: CVPixelBuffer) -> CGImage? {
    var image: CGImage?
    guard VTCreateCGImageFromCVPixelBuffer(pixel, options: nil, imageOut: &image) == noErr else {
      return nil
    }
    return image
  }

  func image(
    converting convert: (CVPixelBuffer) -> CGImage? = PreviewFrames.convert,
    refill: () -> Void = {}
  ) -> CGImage? {
    let (first, replacement, boundary, captured) = lock.withLock {
      (latest, still, since, latestTick)
    }
    guard var pixel = first else { return replacement }
    var tick = captured
    // Try one replacement outside the lock. Never cross a selection change,
    // discard or stop while converting a surface.
    for _ in 0..<2 {
      let image = convert(pixel)
      let current = lock.withLock { () -> (CVPixelBuffer, UInt64)? in
        guard accepting, since == boundary, let latest else { return nil }
        // vx-bot/NOTE: A bad surface can block standby refill indefinitely
        // on an idle window. Keep newer captures already in flight, even
        // if they were taken before conversion failed.
        if latest === pixel, latestTick == tick, image == nil {
          self.latest = nil
          since = tick
        }
        return (latest, latestTick)
      }
      guard let (next, nextTick) = current else { return nil }
      if next === pixel, nextTick == tick {
        // The refill checks the slot again. Call it outside the frame lock.
        if image == nil { refill() }
        return image
      }
      pixel = next
      tick = nextTick
    }
    return nil
  }
}

@MainActor
protocol PreviewTransitioning: AnyObject {
  var isEnabled: Bool { get }
  func locate(pid: pid_t, at point: CGPoint)
  func prepare(_ target: PreviewTransition.Target)
  func reserveCover(pid: pid_t, at point: CGPoint) -> Bool
  func stageReady(pid: pid_t, at point: CGPoint) -> PreviewTransition.Stage
  func preload(_ target: PreviewTransition.Target) async
  func discardPreload()
  func present(_ target: PreviewTransition.Target, wait: Duration, afterLift: Bool) async -> Int?
  func finish(_ token: Int)
  func finishUncovered(_ target: PreviewTransition.Target)
  func leavePreview()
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
    var selection: Int?

    // A small mouse delta on finger lift does not end a swipe. Apply the
    // same limit when a return swipe reaches a still-visible cover.
    static func near(_ anchor: CGPoint, _ point: CGPoint) -> Bool {
      hypot(point.x - anchor.x, point.y - anchor.y) <= 5
    }

    func covers(_ other: Target) -> Bool {
      pid == other.pid && frame == other.frame && selection == other.selection
        && frame.contains(other.point) && Self.near(point, other.point)
    }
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

    func stillConfiguration() -> SCScreenshotConfiguration {
      let config = SCScreenshotConfiguration()
      config.sourceRect = local
      config.width = width
      config.height = height
      config.showsCursor = false
      config.ignoreShadows = true
      // A Preview sheet can appear after the layout check. Keep the still
      // restricted to the verified document window, just like the stream.
      config.includeChildWindows = false
      config.dynamicRange = .sdr
      config.displayIntent = .local
      return config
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
    let screen: CGDirectDisplayID
  }

  // A window-only filter is a capture description. It has no image,
  // stream or output queue. It may be reused on an immediate return only
  // after checking the current owner, fitted layout and screen again.
  private struct Resume {
    let window: CGWindowID
    let pid: pid_t
    let frame: CGRect
    let filter: SCContentFilter
    let screen: CGDirectDisplayID
    let expires: ContinuousClock.Instant
  }

  private var resume: Resume?
  private var permission: Task<Bool, Never>?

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
  private var settlement: Settlement?
  private var verified: ContinuousClock.Instant?
  private var firstRefresh: ContinuousClock.Instant?
  private static let checkInterval = Duration.milliseconds(45)
  private static let preloadLifetime = Duration.milliseconds(250)
  private var standbyWindow: CGWindowID?
  private var showing: Target?
  private var preparing: Target?
  private var preparingNotBefore: UInt64 = 0
  private static let settlingMS = 95

  // Both limits start at the last completed write. Reserving or releasing
  // the same cover again must never move either deadline forward.
  @MainActor struct Settlement {
    let completed: ContinuousClock.Instant
    var reserved = false

    var deadline: ContinuousClock.Instant {
      completed + (reserved ? preloadLifetime : .milliseconds(settlingMS))
    }
  }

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

  private static func screen(_ id: CGDirectDisplayID) -> NSScreen? {
    NSScreen.screens.first {
      ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
        == id
    }
  }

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
    guard Self.enabled, PreviewPage.active == pid else { return }
    // The prior turn may have spent most of the idle allowance in Preview.
    // Renew at contact, before AX can suspend us. The expiry task continues
    // to check front window, bounds and owner throughout the new swipe.
    if let feed {
      if feed.pid == pid, feed.frame.contains(point), showing == nil,
        UserDefaults.standard.bool(forKey: Self.readyKey)
      {
        armExpiry(for: Target(pid: pid, frame: feed.frame, point: point), id: feed.window)
      }
      return
    }
    guard preparing == nil else { return }
    // Keep the in-flight lookup across pointer movement. Prepare checks
    // the live window identity at both points before reusing this work.
    if let resume, resume.pid == pid, resume.frame.contains(point),
      ContinuousClock.now < resume.expires
    {
      if permission == nil {
        permission = Task.detached(priority: .userInitiated) {
          !Task.isCancelled && CGPreflightScreenCaptureAccess()
        }
      }
      return
    }
    if search?.0 == pid { return }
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
    expireLookup(after: .milliseconds(550))
  }

  private func expireLookup(after delay: Duration) {
    listingExpiry?.cancel()
    listingExpiry = Task { [weak self] in
      do { try await Task.sleep(for: delay) } catch { return }
      guard !Task.isCancelled else { return }
      self?.clearListing()
    }
  }

  @concurrent private static func listing() async -> SCShareableContent? {
    guard CGPreflightScreenCaptureAccess(), !Task.isCancelled else { return nil }
    return try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
  }

  private func clearListing() {
    resume = nil
    permission?.cancel()
    permission = nil
    pending?.cancel()
    listingExpiry?.cancel()
    search = nil
    pending = nil
    listingExpiry = nil
  }

  // A callback from a previous window must never cancel its replacement.
  // An explicit stop or denial also ends the opt-in so the next standby
  // check cannot start capturing again without the user's choice.
  static func handleStop(
    _ source: PreviewFrames, current: PreviewFrames?, error: any Error,
    defaults: UserDefaults = .standard, release: () -> Void
  ) {
    guard source === current else { return }
    let failure = error as NSError
    if failure.domain == SCStreamError.errorDomain,
      failure.code == SCStreamError.Code.userStopped.rawValue
        || failure.code == SCStreamError.Code.userDeclined.rawValue
    {
      defaults.set(false, forKey: key)
    }
    release()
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
      feed.frames.checkSelection(t.selection)
      if standbyWindow == nil, t.selection != nil {
        prepareWindow(for: t, feed: feed)
      }
      if setup == nil, refresh == nil, UserDefaults.standard.bool(forKey: Self.readyKey),
        feed.frames.claimRecovery()
      {
        refreshIfIdle(t)
      }
      return
    }
    if let preparing, preparing.pid == t.pid, preparing.frame == t.frame,
      Self.top(preparing) == id
    {
      // Discovery can outlast a selection change in the same spread.
      if let page = t.selection { self.preparing?.selection = page }
      return
    }
    if feed != nil || preparing != nil { cancel() }
    if let search, search.0 == t.pid, search.1 != t.point {
      let prior = Target(pid: t.pid, frame: t.frame, point: search.1)
      if !t.frame.contains(search.1) || Self.top(prior) != id { clearListing() }
    }
    let plan = resume
    resume = nil
    let reuse = plan.flatMap { previous -> Resume? in
      guard previous.window == id, previous.pid == t.pid, previous.frame == t.frame,
        ContinuousClock.now < previous.expires, UserDefaults.standard.bool(forKey: Self.readyKey),
        permission != nil, let first = NSScreen.screens.first,
        let screen = Self.screen(previous.screen),
        Layout(
          target: t, screen: screen.frame, primaryHeight: first.frame.maxY,
          scale: screen.backingScaleFactor) != nil
      else { return nil }
      return previous
    }
    if reuse == nil {
      locate(pid: t.pid, at: t.point)
      // Once a fitted window claims a speculative lookup, its original
      // timer must not cancel the work halfway through stream setup.
      // The gesture still uses its own independent release deadline.
      if pending != nil, UserDefaults.standard.bool(forKey: Self.readyKey) {
        expireLookup(after: .seconds(1.6))
      }
    }
    preparing = t
    preparingNotBefore = 0
    setup = Task { [weak self] in
      guard let self else { return }
      defer {
        if !Task.isCancelled {
          self.preparing = nil
          self.setup = nil
          self.clearListing()
        }
      }
      let filter: SCContentFilter
      let screenID: CGDirectDisplayID
      if let reuse {
        guard await self.permission?.value == true, !Task.isCancelled,
          UserDefaults.standard.bool(forKey: Self.readyKey)
        else { return }
        screenID = reuse.screen
        filter = reuse.filter
      } else {
        guard let candidate = await self.pending?.value, !Task.isCancelled,
          candidate.pid == t.pid, candidate.window.windowID == id, candidate.window.frame == t.frame
        else { return }
        screenID = candidate.display.displayID
        filter = SCContentFilter(display: candidate.display, including: [candidate.window])
      }
      guard !Task.isCancelled, Self.enabled, let first = NSScreen.screens.first,
        Self.top(t) == id, Self.matches(t, id: id), let screen = Self.screen(screenID),
        let layout = Layout(
          target: t, screen: screen.frame, primaryHeight: first.frame.maxY,
          scale: screen.backingScaleFactor)
      else { return }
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
      let output = PreviewFrames { [weak self] source, error in
        guard let self else { return }
        Self.handleStop(source, current: self.feed?.frames, error: error) {
          self.feed = nil
          self.cancel()
        }
      }
      let initial = self.preparing ?? t
      if self.preparingNotBefore != 0 {
        output.discard(stop: false, notBefore: self.preparingNotBefore)
      }
      output.checkSelection(initial.selection)
      let stream = SCStream(filter: filter, configuration: config, delegate: output)
      do {
        try stream.addStreamOutput(
          output, type: .screen,
          sampleHandlerQueue:
            DispatchQueue(label: "app.vezham.panel.preview-turn", qos: .userInitiated))
      } catch { return }
      self.feed = Feed(
        window: id, pid: t.pid, frame: t.frame, layout: layout, frames: output, stream: stream,
        filter: filter, screen: screenID)
      self.armExpiry(for: t, id: id)
      // A new stream can also miss its first swipe. Start one window-only
      // still for a verified standby selection, without delaying the stream.
      if reuse != nil || initial.selection != nil {
        self.refreshIfIdle(initial, starting: true)
      }
      // A verified startup still can arrive before startCapture returns.
      // Size the empty window while both requests are in flight so the
      // first swipe need not pay for the AppKit window on the lift path.
      if initial.selection != nil {
        Task { [weak self, weak stream] in
          guard let self, let stream, let feed = self.feed, feed.stream === stream else { return }
          self.prepareWindow(for: initial, feed: feed)
        }
      }
      if reuse != nil {
        // Give the still up to two capture intervals of priority. This
        // only defers stream startup, never the gesture or its deadline.
        try? await Task.sleep(for: .milliseconds(67))
        guard !Task.isCancelled, self.feed?.stream === stream else { return }
      }
      do {
        try await stream.startCapture()
        if Task.isCancelled || self.feed?.stream !== stream {
          try? await stream.stopCapture()
        } else if initial.selection == nil, self.showing == nil, Self.enabled,
          UserDefaults.standard.bool(forKey: Self.readyKey)
        {
          Self.prepareStandbyPanel(self.panel, frame: layout.window)
        }
      } catch {
        output.stopped(with: error)
      }
    }
  }

  // Creating and sizing the window on first use can take longer than 200 ms.
  // Leave it empty and hidden until display validates the owner and image.
  static func prepareStandbyPanel(_ panel: NSPanel, frame: CGRect) {
    guard !panel.isVisible, panel.frame != frame,
      let view = panel.contentView as? NSImageView, view.image == nil
    else { return }
    panel.setFrame(frame, display: false)
  }

  private func prepareWindow(for target: Target, feed: Feed) {
    guard standbyWindow == nil, showing == nil, Self.enabled,
      UserDefaults.standard.bool(forKey: Self.readyKey), target.selection != nil,
      Self.top(target) == feed.window, Self.matches(target, id: feed.window)
    else { return }
    Self.prepareStandbyPanel(panel, frame: feed.layout.window)
    guard !panel.isVisible, panel.frame == feed.layout.window,
      let view = panel.contentView as? NSImageView, view.image == nil
    else { return }
    // vx-bot/NOTE: WindowServer can spend most of the lift deadline ordering
    // the window. Only position an empty, invisible surface during standby.
    standbyWindow = feed.window
    panel.alphaValue = 0
    panel.order(.above, relativeTo: Int(feed.window))
  }

  static func canReuseOrder(
    standby: CGWindowID?, owner: CGWindowID, visible: Bool, frame: CGRect, expected: CGRect,
    windowBelow: () -> Int
  ) -> Bool {
    standby == owner && visible && frame == expected && windowBelow() == Int(owner)
  }

  private func armExpiry(for t: Target, id: CGWindowID) {
    expiry?.cancel()
    expiry = Task { [weak self] in
      let end = ContinuousClock.now + .seconds(1.6)
      while !Task.isCancelled {
        do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
        guard !Task.isCancelled, let self else { return }
        if PreviewPage.active != t.pid, Self.enabled,
          UserDefaults.standard.bool(forKey: Self.readyKey)
        {
          self.leavePreview()
          return
        }
        guard Self.enabled, Self.matches(t, id: id),
          self.showing != nil || Self.top(t) == id
        else {
          self.cancel()
          return
        }
        if ContinuousClock.now >= end {
          // Expiry always clears pixels and stops capture. A still-eligible
          // window can reuse just its filter on a new verified contact.
          if self.showing == nil, UserDefaults.standard.bool(forKey: Self.readyKey) {
            self.leavePreview()
          } else {
            self.cancel()
          }
          return
        }
      }
    }
  }

  // No new stream or window discovery during the layout probe. Only the active,
  // previously verified window under this pointer can supply an image.
  enum Stage { case unavailable, pending, staged }

  // A dismissal may already be queued ahead of the layout task. Reserve
  // only a completed, visible cover. No pixels are requested or displayed.
  // The watchdog continues to check ownership and present rechecks the point.
  func reserveCover(pid: pid_t, at point: CGPoint) -> Bool {
    guard let showing, settlement != nil, settle != nil, panel.isVisible,
      showing.covers(Target(pid: pid, frame: showing.frame, point: point)),
      Self.enabled, PreviewPage.active == pid
    else { return false }
    if settlement?.reserved != true {
      settlement?.reserved = true
      scheduleDismissal(generation)
    }
    return true
  }

  private func image(from feed: Feed, for target: Target) -> CGImage? {
    feed.frames.image(
      refill: {
        // vx-bot/NOTE: The next standby poll can outlast the gesture.
        // Start one verified refill without waiting or extending its deadline.
        if self.refresh == nil, !Task.isCancelled { self.refreshIfIdle(target) }
      })
  }

  func stageReady(pid: pid_t, at point: CGPoint) -> Stage {
    guard Self.enabled, showing == nil else { return .unavailable }
    guard let feed else {
      guard let preparing, preparing.pid == pid, preparing.frame.contains(point) else {
        return .unavailable
      }
      return .pending
    }
    guard feed.pid == pid, feed.frame.contains(point) else { return .unavailable }
    let target = Target(pid: pid, frame: feed.frame, point: point)
    guard let image = image(from: feed, for: target) else {
      return feed.frames.needsFrame ? .pending : .unavailable
    }
    guard let serial = display(image, for: target, feed: feed) else { return .unavailable }
    preloaded = true
    scheduleDismissal(serial)
    return .staged
  }

  // Let an eligible stream that is already starting use the next two
  // capture intervals while the fingers move. Never start a second stream.
  func preload(_ target: Target) async {
    if showing?.frame == target.frame, reserveCover(pid: target.pid, at: target.point) { return }
    guard showing == nil, feed != nil || preparing != nil,
      let serial = await present(target, wait: .milliseconds(67), afterLift: false)
    else { return }
    preloaded = true
    scheduleDismissal(serial)
  }

  func discardPreload() {
    if preloaded {
      dismiss()
    } else if settlement?.reserved == true, settle != nil {
      // A pan, cancellation or failed probe still owes the previous
      // turn its original settling time, without extending that interval.
      settlement?.reserved = false
      scheduleDismissal(generation)
    }
  }

  // vx-bot/NOTE: After lift, reserve time for the synchronous WindowServer
  // work of showing a new frame. An existing hold skips this work.
  static func frameWait(_ budget: Duration, afterLift: Bool) -> Duration {
    max(.zero, afterLift ? budget - .milliseconds(50) : budget)
  }

  func present(_ target: Target, wait: Duration, afterLift: Bool) async -> Int? {
    guard Self.enabled, !Task.isCancelled else { return nil }
    // Claim an already visible, monitored hold without a second blocking
    // WindowServer lookup. Show checks the focused document, viewport and
    // pages before acting. The watchdog still checks the cover every 45 ms.
    let start = ContinuousClock.now
    let deadline = start + max(.zero, wait)
    if let held = showing, held.covers(target), settle != nil, panel.isVisible, let feed,
      PreviewPage.active == target.pid,
      (held.point == target.point && canReuseCheck()) || stillInFront(target, id: feed.window)
    {
      settle?.cancel()
      settle = nil
      settlement = nil
      preloaded = false
      return await submitted(generation, by: deadline)
    }
    if showing != nil { cancel() }
    let frameDeadline = start + Self.frameWait(wait, afterLift: afterLift)
    guard ContinuousClock.now < frameDeadline else { return nil }
    if feed?.pid != target.pid || feed?.frame != target.frame { prepare(target) }
    // Window lookup and the first image share a single time budget.
    let serial = generation
    while !Task.isCancelled, serial == generation, ContinuousClock.now < frameDeadline {
      if feed == nil, preparing?.pid == target.pid, preparing?.frame == target.frame {
        do { try await Task.sleep(for: .milliseconds(5)) } catch { return nil }
        continue
      }
      guard let feed, feed.pid == target.pid, feed.frame == target.frame else { return nil }
      if let image = image(from: feed, for: target) {
        guard ContinuousClock.now < frameDeadline,
          let token = display(image, for: target, feed: feed)
        else { return nil }
        return await submitted(token, by: deadline)
      }
      do { try await Task.sleep(for: .milliseconds(5)) } catch { return nil }
    }
    return nil
  }

  // Ordering an AppKit window is not a presentation fence. Preview can
  // otherwise redraw before the first committed image reaches the display.
  // Spend at most one refresh inside the existing capture budget. The caller
  // rechecks the release deadline, focus and direction after this suspension.
  static func refreshWait(
    now: ContinuousClock.Instant, refresh: ContinuousClock.Instant?,
    deadline: ContinuousClock.Instant
  ) -> Duration {
    guard let refresh else { return .zero }
    return max(.zero, min(refresh, deadline) - now)
  }

  private func submitted(_ token: Int, by deadline: ContinuousClock.Instant) async -> Int? {
    let wait = Self.refreshWait(now: .now, refresh: firstRefresh, deadline: deadline)
    if wait > .zero { try? await Task.sleep(for: wait) }
    guard generation == token else { return nil }
    guard !Task.isCancelled, Self.enabled, let target = showing,
      PreviewPage.active == target.pid, panel.isVisible
    else {
      cancel()
      return nil
    }
    return token
  }

  private func canReuseCheck() -> Bool {
    guard preloaded, watchdog != nil, let verified else { return false }
    let sinceClick = CGEventSource.secondsSinceLastEventType(
      .combinedSessionState, eventType: .leftMouseDown)
    return Self.recentCheck(at: verified, now: .now, sinceClick: sinceClick)
  }

  static func recentCheck(
    at verified: ContinuousClock.Instant, now: ContinuousClock.Instant, sinceClick: Double
  ) -> Bool {
    let age = now - verified
    guard age >= .zero, age < preloadLifetime else { return false }
    return sinceClick > max(0.05, Double(age / .seconds(1)))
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
    let positioned = Self.canReuseOrder(
      standby: standbyWindow, owner: feed.window, visible: panel.isVisible,
      frame: panel.frame, expected: feed.layout.window
    ) {
      guard let first = NSScreen.screens.first else { return 0 }
      let point = CGPoint(x: target.point.x, y: first.frame.maxY - target.point.y)
      return NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: panel.windowNumber)
    }
    standbyWindow = nil
    showing = target
    if panel.frame != feed.layout.window {
      panel.setFrame(feed.layout.window, display: false)
    }
    view.image = NSImage(cgImage: image, size: target.frame.size)
    panel.displayIfNeeded()
    if !positioned { panel.order(.above, relativeTo: Int(feed.window)) }
    // Recheck the owner and bounds after ordering, before flushing the
    // new surface. A window description read immediately after the flush
    // can block input until the compositor finishes that frame.
    guard Self.matches(target, id: feed.window) else {
      cancel()
      return nil
    }
    panel.display()
    panel.alphaValue = 1
    // Commit the cover before the separate Preview process receives Show.
    // A staged cover pays the refresh interval once, while fingers are moving.
    CATransaction.flush()
    let interval = panel.screen?.minimumRefreshInterval ?? 0
    firstRefresh = .now + .seconds(min(1.0 / 30, interval > 0 ? interval : 1.0 / 60))
    armWatchdog(for: target, id: feed.window, serial: serial)
    guard !Task.isCancelled, generation == serial, Self.enabled,
      coversWindow(target, id: feed.window)
    else {
      cancel()
      return nil
    }
    verified = .now
    return serial
  }

  private func armWatchdog(for target: Target, id: CGWindowID, serial: Int) {
    // Focus changes, a moved window and local clicks must not leave a
    // stale document on screen. Bound the hold even if Preview is busy.
    watchdog?.cancel()
    let shown = ContinuousClock.now
    watchdog = Task { [weak self] in
      while !Task.isCancelled {
        do { try await Task.sleep(for: Self.checkInterval) } catch { return }
        guard !Task.isCancelled, let self, self.generation == serial else { return }
        guard Self.enabled, self.stillInFront(target, id: id),
          CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseDown)
            > 0.05
        else {
          self.cancel()
          return
        }
        self.verified = .now
        if ContinuousClock.now - shown >= .milliseconds(900) {
          // Release the hold even if Preview is busy. A still-eligible
          // standby stream keeps its normal expiry for the next swipe.
          if UserDefaults.standard.bool(forKey: Self.readyKey) {
            let completed = self.settle != nil && !self.preloaded
            self.feed?.frames.discard(stop: false)
            self.dismiss()
            if completed { self.refreshIfIdle(target) }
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

  // A native page turn can beat the first still. It has no hold to
  // dismiss, but that earlier selection must not cover the next swipe.
  func finishUncovered(_ target: Target) {
    guard showing == nil else { return }
    // The uncovered counter can still be changing when Show returns.
    // Apply the same settling interval to capture timestamps as a visible
    // cover would. Never delay the page action or extend the lift deadline.
    let interval = CMTime(value: Int64(Self.settlingMS), timescale: 1_000)
    let boundary = mach_absolute_time() + CMClockConvertHostTimeToSystemUnits(interval)
    if preparing?.pid == target.pid, preparing?.frame == target.frame {
      preparing?.selection = nil
      preparingNotBefore = boundary
    }
    guard let feed, feed.pid == target.pid, feed.frame == target.frame else { return }
    refresh?.cancel()
    refresh = nil
    feed.frames.discard(stop: false, notBefore: boundary)
    if Self.enabled, UserDefaults.standard.bool(forKey: Self.readyKey) {
      armExpiry(for: target, id: feed.window)
      refreshIfIdle(target)
    }
  }

  func finish(_ serial: Int) {
    guard generation == serial else { return }
    // A slow page action consumes part of the standby interval. Start
    // counting idle time at completion so the next poll can refill the
    // empty slot. The cover still has its original dismissal deadline.
    if let target = showing, let feed, Self.enabled,
      UserDefaults.standard.bool(forKey: Self.readyKey)
    {
      armExpiry(for: target, id: feed.window)
    }
    settlement = Settlement(completed: .now)
    scheduleDismissal(serial)
  }

  private func scheduleDismissal(_ serial: Int) {
    settle?.cancel()
    // The early hold can span an in-flight layout probe. This bounds
    // unused pixels only. The release deadline still belongs to Contact.
    let end = settlement?.deadline ?? (.now + Self.preloadLifetime)
    settle = Task { [weak self] in
      do { try await Task.sleep(until: end, clock: .continuous) } catch { return }
      // The timer can finish sleeping while AppKit is busy. A turn may
      // have claimed this same window before the timer regains the main actor.
      guard !Task.isCancelled, self?.generation == serial else { return }
      guard let self else { return }
      let finished = self.preloaded ? nil : self.showing
      self.dismiss()
      if let finished {
        // Preview can still draw the previous counter after Show returns.
        // Reject every frame from the covered interval, even a late callback.
        self.feed?.frames.discard(stop: false)
        self.refreshIfIdle(finished)
      }
    }
  }

  // Preview sometimes finishes drawing before the page action returns.
  // After clearing the old spread the stream can then emit only idle
  // samples. Refill that empty slot once, outside the swipe deadline.
  private func refreshIfIdle(_ target: Target, starting: Bool = false) {
    guard let feed, feed.frames.needsFrame, UserDefaults.standard.bool(forKey: Self.readyKey)
    else { return }
    let serial = generation
    // Store the handle before capture can finish. An immediate failure must
    // not overwrite the cleanup with a completed task that blocks recovery.
    refresh = Task { [weak self] in
      defer {
        if self?.generation == serial, !Task.isCancelled { self?.refresh = nil }
      }
      @MainActor func eligible() -> Bool {
        !Task.isCancelled && self?.generation == serial && self?.showing == nil
          && self?.feed?.stream === feed.stream && feed.frames.needsFrame
          && Self.enabled && UserDefaults.standard.bool(forKey: Self.readyKey)
          && Self.top(target) == feed.window && Self.matches(target, id: feed.window)
      }
      let delay = feed.frames.refillDelay
      if delay > .zero {
        do { try await Task.sleep(for: delay) } catch { return }
      }
      guard eligible() else { return }
      let current: Target
      if starting {
        current = target
      } else {
        guard let fitted = await PreviewPage.fittedWindow(pid: target.pid),
          fitted.frame == target.frame, eligible()
        else { return }
        current = fitted
        feed.frames.checkSelection(fitted.selection)
      }
      let config = feed.layout.stillConfiguration()
      let requestedAt = mach_absolute_time()
      guard
        let image = try? await SCScreenshotManager.captureScreenshot(
          contentFilter: feed.filter, configuration: config
        ).sdrImage, image.width == feed.layout.width, image.height == feed.layout.height,
        eligible()
      else { return }
      feed.frames.supplyIfEmpty(image, page: current.selection, requestedAt: requestedAt)
    }
  }

  func leavePreview() {
    if feed == nil, resume != nil {
      permission?.cancel()
      permission = nil
      return
    }
    let plan = feed.map {
      Resume(
        window: $0.window, pid: $0.pid, frame: $0.frame, filter: $0.filter,
        screen: $0.screen, expires: .now + .seconds(2))
    }
    cancel()
    resume = plan
    if let deadline = plan?.expires {
      listingExpiry = Task { [weak self] in
        do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
        guard !Task.isCancelled, self?.resume?.expires == deadline else { return }
        self?.clearListing()
      }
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
    verified = nil
    firstRefresh = nil
    preloaded = false
    generation &+= 1
    watchdog?.cancel()
    watchdog = nil
    settle?.cancel()
    settle = nil
    settlement = nil
    guard showing != nil || standbyWindow != nil else { return }
    standbyWindow = nil
    showing = nil
    panel.orderOut(nil)
    (panel.contentView as? NSImageView)?.image = nil
  }
}
