import AppKit
import Combine
import SwiftUI

@main
struct PanelApp: App {
  @NSApplicationDelegateAdaptor(StatusController.self) private var controller

  var body: some Scene {
    Settings { EmptyView() }
      .commands {
        CommandGroup(after: .toolbar) {
          Button("Show Panel") { controller.showPanel() }
          Button("Show Pulse") { controller.showPulse() }
          Button("Open Pulse Dashboard") { controller.showDashboard() }
        }
      }
  }
}

@MainActor
final class StatusController: NSObject, NSApplicationDelegate, NSWindowDelegate {
  private let model = PanelModel(launch: true)
  private var preferencesWindow: NSWindow?
  private var item: NSStatusItem?
  private var networkSpeed: NetworkSpeedDisplay?
  private let pulseSymbol = PulseSymbol()
  private var linkBadge: LinkMenuBadge?
  private let dashboard = PulseDashboardController()
  private var motionSettings: AnyCancellable?
  private var lastCPU: Double?
  private var liveLink: AnyCancellable?
  private var visibility: AnyCancellable?
  private var window: ControlWindow?

  func applicationDidFinishLaunching(_ notification: Notification) {
    liveLink = model.link.$online.combineLatest(model.link.$state)
      .map { online, state in !online.isEmpty || state == .inviting || state == .connecting }
      .removeDuplicates()
      .sink { [weak self] active in self?.model.lag.linkChanged(active) }
    model.alerts.start()
    model.link.start()
    model.link.restoreMediaKeys()
    model.shortcuts.activate()
    model.togglePulse = { [weak self] in self?.showPulse() }
    model.openPulseDashboard = { [weak self] in self?.showDashboard() }
    model.closeMenu = { [weak self] in self?.window?.close() }
    model.openPreferences = { [weak self] in self?.showPreferences() }
    model.link.presentTransfer = { [weak self] in
      guard let self else { return }
      self.model.showLink = false
      self.item?.isVisible = true
      if self.window == nil { self.presentControls() }
    }
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    self.item = item
    guard let button = item.button else { return }
    networkSpeed = NetworkSpeedDisplay(item: item)
    networkSpeed?.onCPU = { [weak self] load in
      guard let self else { return }
      lastCPU = load
      if let owner = self.item?.button, pulseSymbol.superview != nil,
        let character = model.pulseOptions.menuCharacter, let load,
        model.pulseOptions.animateIcon && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
      {
        pulseSymbol.show(
          on: owner, character: character, reversed: model.pulseOptions.reverseIcon == true,
          playing: true, load: load)
      }
    }
    motionSettings = NSWorkspace.shared.notificationCenter.publisher(
      for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification
    )
    .receive(on: RunLoop.main)
    .sink { [weak self] _ in self?.updateVisibility() }
    button.target = self
    button.action = #selector(togglePanel)
    button.sendAction(on: [.leftMouseDown, .rightMouseDown])
    let changes = model.$screens.map { screens in
      Publishers.MergeMany(screens.map(\.objectWillChange))
    }.switchToLatest()
    visibility = model.objectWillChange.merge(
      with: model.link.objectWillChange, changes, model.pulse.tools.objectWillChange
    )
    .receive(on: RunLoop.main)
    .sink { [weak self] in self?.updateVisibility() }
    updateVisibility()
  }

  private func updateVisibility() {
    guard let item else { return }
    let visible =
      window != nil || model.menuIconVisible || !model.link.attention.isEmpty
      || model.link.pausedAll
    if item.isVisible != visible { item.isVisible = visible }
    let options = model.pulseOptions
    let cup = model.pulse.tools.enabled && options.showCup
    let attention = !model.link.attention.isEmpty
    let status = model.link.menuStatus
    let title = "Panel • " + status.detail + (attention ? "\nReview transfer" : "")
    let help = status.hover(reviewTransfer: attention)
    if item.button?.toolTip != help { item.button?.toolTip = help }
    // vx-bot/NOTE: Connected peers can change without changing the silent hover state.
    if item.button?.accessibilityLabel() != title { item.button?.setAccessibilityLabel(title) }
    let icon = options.showIcon || (options.metrics.isEmpty && !model.showNetworkSpeed)
    let content = PanelMenuContent.select(
      link: status.state, visible: visible, icon: icon, character: options.menuCharacter,
      transfer: attention, awake: cup)
    if let linkBadge, content != .link(linkBadge.rootView.state) {
      linkBadge.removeFromSuperview()
      self.linkBadge = nil
    }
    let animate: Bool
    if case .pulse(let character) = content, let button = item.button {
      animate = options.animateIcon && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
      pulseSymbol.show(
        on: button, character: character, reversed: options.reverseIcon == true,
        playing: animate, load: lastCPU)
    } else {
      animate = false
      pulseSymbol.hide()
      if case .link(let state) = content, let button = item.button,
        let panel = PanelMenuIcon.image(transfer: false, awake: false)
      {
        if linkBadge == nil {
          let view = LinkMenuBadge(rootView: LinkMenuGlyph(state: state, panel: panel))
          view.attach(to: button)
          linkBadge = view
        }
      } else {
        let image = PanelMenuIcon.image(transfer: content == .transfer, awake: content == .awake)
        if item.button?.image !== image { item.button?.image = image }
      }
    }
    networkSpeed?.setEnabled(
      visible && model.showNetworkSpeed,
      metrics: visible ? options.metrics : [], icon: content != .hidden, animateIcon: animate,
      colors: model.networkColors, layout: model.pulseLayout)
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    showPreferences()
    return false
  }

  private func showPreferences() {
    window?.close()
    if model.screens.isEmpty { model.refresh() }
    if preferencesWindow == nil {
      let controller = NSHostingController(rootView: PanelSettings(model: model))
      let settings = NSWindow(contentViewController: controller)
      settings.styleMask = [.titled, .closable, .miniaturizable]
      settings.title = "Panel Settings"
      settings.isReleasedWhenClosed = false
      settings.setFrameAutosaveName("Panel Settings")
      settings.center()
      preferencesWindow = settings
    }
    NSApp.activate(ignoringOtherApps: true)
    preferencesWindow?.makeKeyAndOrderFront(nil)
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    let jobs = [model.clean.job, model.pulse.job].compactMap { $0 }
    guard !jobs.isEmpty else { return .terminateNow }
    model.clean.stop()
    model.pulse.shutdown()
    Task {
      for job in jobs { await job.value }
      sender.reply(toApplicationShouldTerminate: true)
    }
    return .terminateLater
  }

  func applicationWillTerminate(_ notification: Notification) {
    model.lidOverride.shutdown()
    model.lag.shutdown()
    model.alerts.shutdown()
    model.cleaner.stop(.quit, restore: false)
    model.pulse.tools.shutdown()
    networkSpeed?.setEnabled(false)
    model.link.shutdown()
    model.shortcuts.deactivate()
    for screen in model.screens { screen.stop() }
  }

  func showPanel() {
    guard window == nil else { return }
    item?.isVisible = true
    model.showLink = false
    presentControls()
  }

  func showDashboard() {
    dashboard.show(model)
    window?.close()
  }

  func showPulse() {
    if model.pulse.isPresented, let window {
      window.close()
      return
    }
    window?.close()
    item?.isVisible = true
    model.showLink = false
    presentControls(startPulse: true)
  }

  @objc private func togglePanel() {
    let right = NSApp.currentEvent?.type == .rightMouseDown
    let action = right ? model.pulseOptions.right : model.pulseOptions.left
    if model.link.attention.isEmpty && !NSEvent.modifierFlags.contains(.option) {
      if action == .preferences {
        showPreferences()
        return
      }
      if action == .pulse {
        showPulse()
        return
      }
    }
    if let window {
      window.close()
      return
    }
    if let peer = model.link.peers.first(where: { model.link.attention.contains($0.id) }),
      model.link.state != .inviting, model.link.state != .connecting
    {
      model.link.targetMac = peer.id
      model.link.adding = false
      model.showLink = false
    }
    presentControls()
  }

  private func presentControls(startPulse: Bool = false) {
    guard let anchor = item?.button?.window, let screen = anchor.screen else { return }
    let panel = ControlWindow(
      model: model, anchor: anchor.frame, screen: screen, startPulse: startPulse)
    window = panel
    panel.delegate = self
    item?.button?.highlight(true)
    panel.present()
  }

  func windowDidResignKey(_ notification: Notification) {
    // vx-bot/NOTE: Moving to the other Mac during pairing can take focus away from the menu.
    if window?.attachedSheet != nil { return }
    if model.showLink && model.link.state == .inviting { return }
    if let anchor = item?.button?.window, anchor.frame.contains(NSEvent.mouseLocation) { return }
    window?.close()
  }

  func windowWillClose(_ notification: Notification) {
    model.pulse.stop()
    model.link.dismissInvitation()
    window?.delegate = nil
    window = nil
    item?.button?.highlight(false)
    updateVisibility()
  }
}

final class ControlWindow: NSPanel {
  private let surround = PanelSurround()
  private let edgeWindow = NSPanel(
    contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
    defer: false)
  private(set) var panelFrame = CGRect.zero

  override var canBecomeKey: Bool { true }
  override func cancelOperation(_ sender: Any?) { close() }

  init(model: PanelModel, anchor: NSRect, screen: NSScreen, startPulse: Bool = false) {
    super.init(
      contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered, defer: false)
    isReleasedWhenClosed = false
    hidesOnDeactivate = false
    backgroundColor = .clear
    isOpaque = false
    hasShadow = false
    level = .popUpMenu
    collectionBehavior = [.transient, .fullScreenAuxiliary, .moveToActiveSpace]
    // vx-bot/NOTE: The fade extends beyond the menu. It must never become key
    // or intercept a click outside the controls.
    edgeWindow.isReleasedWhenClosed = false
    edgeWindow.hidesOnDeactivate = false
    edgeWindow.isOpaque = false
    edgeWindow.backgroundColor = .clear
    edgeWindow.hasShadow = false
    edgeWindow.ignoresMouseEvents = true
    edgeWindow.level = level
    edgeWindow.collectionBehavior = collectionBehavior
    let fadeHost = NSHostingView(rootView: PanelEdgeBackdrop(surround: surround))
    fadeHost.sizingOptions = []
    edgeWindow.contentView = fadeHost
    edgeWindow.setAccessibilityElement(false)
    let bounds = screen.frame
    let room = max(180, anchor.minY - bounds.minY - 76)
    let content = PanelView(model: model, availableHeight: room, startPulse: startPulse)
      .environment(\.panelSurround, surround)
      .fixedSize()
      .onGeometryChange(for: CGSize.self) {
        $0.size
      } action: { [weak self] size in
        self?.position(size, anchor: anchor, bounds: bounds)
      }
    let host = NSHostingView(rootView: content)
    let size = host.fittingSize
    host.sizingOptions = []
    contentView = host
    position(size, anchor: anchor, bounds: bounds)
  }

  override func close() {
    if edgeWindow.parent === self { removeChildWindow(edgeWindow) }
    edgeWindow.orderOut(nil)
    super.close()
  }

  func present() {
    makeKeyAndOrderFront(nil)
    // AppKit can adjust the frame on presentation to keep it on the display.
    alignBackdrop()
    if edgeWindow.parent == nil { addChildWindow(edgeWindow, ordered: .below) }
    // vx-bot/NOTE: Keep sliders out of keyboard focus until the user navigates to them.
    makeFirstResponder(nil)
  }

  private func position(_ size: CGSize, anchor: NSRect, bounds: NSRect) {
    let size = CGSize(width: ceil(size.width), height: ceil(size.height))
    let x = max(bounds.minX, min(anchor.midX - size.width / 2, bounds.maxX - size.width))
    let y = max(bounds.minY, anchor.minY - size.height)
    let next = NSRect(origin: NSPoint(x: x.rounded(), y: y.rounded()), size: size)
    guard panelFrame != next else { return }
    panelFrame = next
    setFrame(next, display: false)
    alignBackdrop()
  }

  private func alignBackdrop() {
    let inset = -PanelEdgeBackdrop.margin
    let target = frame.insetBy(dx: inset, dy: inset)
    if edgeWindow.frame != target { edgeWindow.setFrame(target, display: false) }
  }
}
