import ScreenCaptureKit
import SwiftUI
import Testing

@testable import LinkKit
@testable import Panel

// vx-bot/NOTE: Only one AppKit window can hold keyboard focus during an interaction test.
@Suite(.serialized) @MainActor struct PanelWindowTests {
  @Test func displayIDsMatchAppKit() {
    _ = NSApplication.shared
    let model = PanelModel()
    let ids = Mirroring.displays().map(\.displayID)
    #expect(model.screens.map(\.id) == ids)
  }

  @Test func settingsAndCalibrationLayout() throws {
    _ = NSApplication.shared
    let suite = "app.vezham.panel.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = PanelModel(defaults: defaults)
    let display = try #require(model.screens.first)
    let settings = NSHostingView(rootView: PanelSettings(model: model))
    #expect(settings.fittingSize == CGSize(width: 600, height: 510))
    let calibration = NSHostingView(rootView: MonitorCalibration(screen: display, refresh: {}))
    #expect(calibration.fittingSize == CGSize(width: 500, height: 550))
    #expect(!model.link.mediaKeys)
    #expect(model.options.startup == .read)
  }

  @Test func mirrorShortcutRespectsBrightnessKeysAndKeepsFailuresVisible() throws {
    _ = NSApplication.shared
    let suite = "app.vezham.panel.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = PanelModel(defaults: defaults)
    let original = model.screens
    let screen = try #require(original.first { !$0.identity.isVirtual })
    model.screens = [screen]
    #expect(!model.link.canMirror())
    model.screens = [screen, screen]
    #expect(model.link.canMirror())
    for mode in [ShortcutMode.custom, .off] {
      model.shortcuts.options.brightness = mode
      #expect(!model.link.canMirror())
    }
    model.screens = original
    model.error = "Mirroring unavailable"
    model.refresh()
    #expect(model.error == "Mirroring unavailable")
  }

  @Test func linkedMacControlsStayOnMainPanel() throws {
    _ = NSApplication.shared
    let suite = "panel.devices." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = TrustStore(secrets: LocalKeys(), metadata: nil) { _ in }
    let mini = TrustedPeer(id: UUID(), name: "Mac mini", receiving: false, enabled: true)
    try store.save(mini, secret: Channel.makeCode())
    let pool = Connections(store: store) { _, _, _ in }
    let link = LinkModel(defaults: defaults, storage: store, pool: pool, secureInput: { false })
    link.start(desktopReady: { true })
    defer { link.shutdown() }
    pool.status(mini.id, true)
    #expect(link.targetMac == nil)
    link.targetMac = mini.id
    func linkSize() -> CGSize {
      NSHostingView(rootView: LinkView(link: link)).fittingSize
    }
    func controlSize() -> CGSize {
      NSHostingView(rootView: ConnectedMacControls(link: link, peer: mini)).fittingSize
    }
    let saved = linkSize()
    let compact = NSHostingView(rootView: LinkView(link: link, availableHeight: 270))
    #expect(compact.fittingSize == CGSize(width: 292, height: 270))
    let waiting = controlSize()
    let display = RemoteLevels(
      id: "display:1", name: "Display", brightness: 0.4, contrast: 0.5, volume: 1, muted: true)
    let sound = RemoteLevels(id: "audio:1", name: "Sound", volume: 0.1, muted: false)
    pool.message(mini.id, .levels([display, sound]))
    let connected = controlSize()
    #expect(connected.width == 292 && connected.height > waiting.height)
    #expect(linkSize() == saved)
    var sender = Transfer()
    let message = sender.start(kind: .file, name: "Test.txt", data: Data([1]))
    let offer = try #require(message)
    pool.message(mini.id, .transfer(offer))
    #expect(link.attention == [mini.id])
    #expect(linkSize() == saved)
    pool.status(mini.id, false)
    #expect(link.targetMac == nil)
  }

  @Test func switchEdgeUsesTheSelectedMacWithoutGrantingControl() throws {
    _ = NSApplication.shared
    let suite = "panel.edges." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = TrustStore(secrets: LocalKeys(), metadata: nil) { _ in }
    let mini = TrustedPeer(id: UUID(), name: "Mini", receiving: false, enabled: true)
    let air = TrustedPeer(id: UUID(), name: "Air", receiving: true, enabled: false)
    for peer in [mini, air] { try store.save(peer, secret: Channel.makeCode()) }
    let link = LinkModel(defaults: defaults, storage: store)
    let menu = SwitchEdgeMenu(link: link)
    #expect(menu.selected == nil)
    let size = NSHostingView(rootView: menu).fittingSize
    #expect(size.width < 150 && size.height > 0 && size.height <= 32)

    link.targetMac = mini.id
    let target = try #require(menu.selected)
    #expect(target.id == mini.id)
    link.setEdge(target, .upper)
    #expect(menu.selected?.edge.switchTitle == "Upper right")
    #expect(menu.selected?.edge.opposite.positionName == "left")
    #expect(link.peers.allSatisfy { !$0.input })
    #expect(link.reverseInput.isEmpty)
    link.targetMac = nil
    #expect(menu.selected == nil)
    link.forget(air)
    #expect(menu.selected?.id == mini.id)
  }

  @Test func devicePickerFitsLongNamesAndTransfers() {
    _ = NSApplication.shared
    let mini = TrustedPeer(id: UUID(), name: "Mini", receiving: false, enabled: true)
    let air = TrustedPeer(
      id: UUID(), name: String(repeating: "MacBook Air ", count: 5), receiving: true, enabled: true)
    for peers in [[mini], [mini, air]] {
      let picker = MacPicker(macs: peers, attention: [mini.id], selection: .constant(mini.id))
      let size = NSHostingView(rootView: picker).fittingSize
      #expect(size.width == 292 && size.height > 0 && size.height < 65)
    }
  }

  @Test func menuLayouts() async throws {
    _ = NSApplication.shared
    let model = PanelModel()
    #expect(model.link.state == .idle)
    #expect(!model.link.mediaKeys)
    for tab in 0...1 {
      model.showLink = tab == 1
      let screen = try #require(NSScreen.main)
      let anchor = NSRect(x: screen.frame.midX, y: screen.visibleFrame.maxY, width: 26, height: 24)
      let window = ControlWindow(model: model, anchor: anchor, screen: screen)
      defer { window.close() }
      let size = window.panelFrame.size
      #expect(size.width == 316)
      #expect(size.height > 140 && size.height < 750)
      #expect(!window.isOpaque)
      #expect(!window.hasShadow)
      #expect(window.menuBackground.window === window)
      #expect(window.menuBackground.hitTest(.zero) == nil)
      #expect(window.frame.contains(window.panelFrame))
      #expect(window.menuBackground.frame.size == window.frame.size)
      #expect(window.menuBackground.subviews.isEmpty)
      #expect(window.menuBackground.contentFilters.isEmpty)
      #expect(window.menuBackground.backgroundFilters.isEmpty)
      #expect(window.menuBackground.layer?.mask == nil)
      let shade = try #require(
        window.menuBackground.layer?.sublayers?.first { $0.shadowPath != nil })
      #expect(shade.shadowOpacity == 0.06)
      #expect(window.panelFrame.maxY == anchor.minY)
      #expect(window.frame.maxY == anchor.minY)
      guard let output = ProcessInfo.processInfo.environment["PANEL_PREVIEWS"] else { continue }
      window.level = .normal
      window.present()
      let area = window.frame
      let background = NSWindow(
        contentRect: area, styleMask: .borderless,
        backing: .buffered, defer: false)
      background.isReleasedWhenClosed = false
      background.ignoresMouseEvents = true
      defer { background.close() }
      background.contentView = NSHostingView(rootView: PreviewPattern())
      background.order(.below, relativeTo: window.windowNumber)
      for (appearance, suffix) in [(NSAppearance.Name.darkAqua, ""), (.aqua, "-light")] {
        window.appearance = NSAppearance(named: appearance)
        background.appearance = window.appearance
        window.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(350))
        let content = try await SCShareableContent.currentProcess
        let ids = [window, background].map { $0.windowNumber }
        let ownWindows = content.windows.filter { ids.contains(Int($0.windowID)) }
        try #require(ownWindows.count == ids.count)
        let displayID = try #require(screen.cgDirectDisplayID)
        let display = try #require(content.displays.first { $0.displayID == displayID })
        let config = SCStreamConfiguration()
        config.width = Int(area.width * 2)
        config.height = Int(area.height * 2)
        config.sourceRect = CGRect(
          x: area.minX - screen.frame.minX, y: screen.frame.maxY - area.maxY, width: area.width,
          height: area.height)
        config.showsCursor = false
        config.ignoreShadowsDisplay = false
        let filter = SCContentFilter(display: display, including: ownWindows)
        let image = try await SCScreenshotManager.captureImage(
          contentFilter: filter, configuration: config)
        let bitmap = NSBitmapImageRep(cgImage: image)
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        try png.write(
          to: URL(fileURLWithPath: output).appendingPathComponent("panel-\(tab)\(suffix).png"))
      }
    }
  }

  @Test func appKitBackgroundOnlyDrawsShadow() throws {
    _ = NSApplication.shared
    let padding = MenuBackground.margin - PanelView.inset
    let panel = CGRect(x: padding, y: padding, width: 316, height: 348)
    let tiles = panel.insetBy(dx: PanelView.inset, dy: PanelView.inset)
    let background = MenuBackground(frame: panel.insetBy(dx: -padding, dy: -padding))
    background.layout(around: panel, footer: CGSize(width: 104, height: 28))
    #expect(background.layer?.sublayers?.count == 1)
    let shadow = try #require(background.layer?.sublayers?.first { $0.shadowPath != nil })
    #expect(shadow.shadowOpacity == 0.06)
    #expect(shadow.shadowRadius == 14)
    #expect(shadow.filters?.isEmpty ?? true)
    #expect(shadow.backgroundFilters?.isEmpty ?? true)
    #expect(shadow.mask == nil)
    let outline = try #require(shadow.shadowPath)
    #expect(outline.boundingBoxOfPath == tiles.insetBy(dx: 3, dy: 3))
    #expect(outline.contains(CGPoint(x: tiles.midX, y: tiles.minY + 12)))
    #expect(!outline.contains(CGPoint(x: tiles.minX + 40, y: tiles.minY + 12)))
  }

  @Test func clearGlassAlwaysHasABackdrop() {
    let standard = PanelMaterial(reduceTransparency: false, contrast: .standard)
    #expect(standard.glass == .clear)
    #expect(standard.backdrop != nil)
    for (reduced, contrast) in [
      (true, ColorSchemeContrast.standard), (false, .increased), (true, .increased),
    ] {
      let accessible = PanelMaterial(reduceTransparency: reduced, contrast: contrast)
      #expect(accessible.glass == .regular)
      #expect(accessible.backdrop == nil)
    }
  }

  @Test func materialFollowsFooterSize() throws {
    _ = NSApplication.shared
    for size in [CGSize(width: 104, height: 28), CGSize(width: 140, height: 24)] {
      let mask = PanelMaterialMask(footerSize: size).frame(width: 316, height: 280)
      let image = try #require(ImageRenderer(content: mask).cgImage)
      let pixels = NSBitmapImageRep(cgImage: image)
      func covered(_ x: Int, _ y: Int) throws -> Bool {
        try #require(pixels.colorAt(x: x, y: y)).alphaComponent > 0.5
      }
      // vx-bot/NOTE: The material bridges the rows and narrows to the measured footer.
      #expect(try covered(158, 158))
      #expect(try covered(158, 232))
      #expect(try covered(158, 248))
      #expect(try !covered(30, 248))
      #expect(try covered(218, 248) == (size.width > 120))
      #expect(try !covered(158, 277))
    }
  }

  @Test func linkKeepsMenuAnchored() async throws {
    _ = NSApplication.shared
    let model = PanelModel()
    let screen = try #require(NSScreen.main)
    let anchor = NSRect(
      x: screen.frame.maxX - 32, y: screen.visibleFrame.maxY, width: 26, height: 24)
    let window = ControlWindow(model: model, anchor: anchor, screen: screen)
    defer { window.close() }
    window.orderBack(nil)
    // vx-bot/NOTE: External display discovery can add controls after the first layout.
    // Compare the same monitor configuration on both sides of the Link toggle.
    let deadline = ContinuousClock.now + .seconds(5)
    repeat {
      try await Task.sleep(for: .milliseconds(50))
    } while model.probing && ContinuousClock.now < deadline
    try #require(!model.probing)
    try await Task.sleep(for: .milliseconds(100))
    let original = window.panelFrame
    let originalBackground = window.frame
    model.showLink = true
    try await Task.sleep(for: .milliseconds(350))
    #expect(window.panelFrame.maxY == original.maxY)
    #expect(window.panelFrame.maxX == screen.frame.maxX)
    #expect(window.panelFrame.height != original.height)
    #expect(window.frame != originalBackground)
    #expect(window.frame.maxX == screen.frame.maxX)
    #expect(window.frame.maxY == anchor.minY)
    #expect(window.frame.contains(window.panelFrame))
    model.showLink = false
    try await Task.sleep(for: .milliseconds(350))
    #expect(window.panelFrame.maxY == original.maxY)
    #expect(window.panelFrame.maxX == original.maxX)
    #expect(window.frame == originalBackground)
  }

  @Test func menuClosesAtLeftEdge() throws {
    _ = NSApplication.shared
    let screen = try #require(NSScreen.main)
    let anchor = NSRect(x: screen.frame.minX, y: screen.visibleFrame.maxY, width: 26, height: 24)
    let window = ControlWindow(model: PanelModel(), anchor: anchor, screen: screen)
    window.orderBack(nil)
    #expect(window.panelFrame.minX == screen.frame.minX)
    #expect(window.panelFrame.maxY == anchor.minY)
    #expect(window.frame.minX == screen.frame.minX)
    #expect(window.isVisible)
    window.cancelOperation(nil)
    #expect(!window.isVisible)
    #expect(window.childWindows?.isEmpty ?? true)
  }

  @Test(arguments: [LayoutDirection.leftToRight, .rightToLeft])
  func nativeSliderAdjustsValue(direction: LayoutDirection) async throws {
    _ = NSApplication.shared
    var value = 0.5
    let host = NSHostingView(
      rootView: LevelSlider(name: "Volume", amount: value) { value = $0 }.environment(
        \.layoutDirection, direction))
    let window = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: 200, height: 32),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderBack(nil)
    defer { window.close() }
    window.displayIfNeeded()
    try await Task.sleep(for: .milliseconds(150))
    let point = NSPoint(x: host.bounds.width * 0.75, y: host.bounds.midY)
    let position = host.convert(point, to: nil)
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      let event = try #require(
        NSEvent.mouseEvent(
          with: type, location: position, modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime,
          windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1,
          pressure: 1)
      )
      window.sendEvent(event)
    }
    let expected = direction == .rightToLeft ? 0.25 : 0.75
    #expect(abs(value - expected) < 0.1)
  }
}

private struct PreviewPattern: View {
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    VStack(spacing: 0) {
      (scheme == .dark ? Color(white: 0.15) : Color(white: 0.95)).frame(height: 133)
      (scheme == .dark
        ? Color(red: 0.08, green: 0.23, blue: 0.11) : Color(red: 0.64, green: 0.87, blue: 0.72))
    }
  }
}
