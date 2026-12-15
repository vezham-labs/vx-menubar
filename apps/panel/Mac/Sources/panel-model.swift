import AppKit
import DisplayKit
import SwiftUI

@MainActor
final class PanelModel: ObservableObject {
  @Published var screens: [Screen] = []
  @Published var audio = OutputAudio()
  @Published var probing = false
  @Published var error: String?
  @Published var showLink = false
  private let bus = ExternalDisplays()
  private var refreshTask: Task<Void, Never>?
  private var subscriptions: [NSObjectProtocol] = []
  private var suspensions = Set<Notification.Name>()

  let link: LinkModel
  let shortcuts: ShortcutModel
  var openPreferences: () -> Void = {}
  private let defaults: UserDefaults
  private let preferences: Preferences<PanelOptions>
  private var shouldRestore = false
  private var waitingForMenu = false
  @Published var options: PanelOptions {
    didSet {
      preferences.write(options)
      for screen in screens { screen.smoothBrightness = options.smoothBrightness }
    }
  }
  var menuIconVisible: Bool {
    let systemSlider = options.showSystemAudio && audio.volume != nil
    let displaySlider = screens.contains { display in
      if options.displayFilter == .external && display.builtIn { return false }
      return display.visibleControls.contains { $0 != .mute }
    }
    return options.menuIcon.visible(
      linked: link.state != .idle, waiting: waitingForMenu,
      external: screens.contains { !$0.builtIn }, sliders: systemSlider || displaySlider)
  }

  let hud = LevelHUD()
  init(defaults: UserDefaults = .standard, launch: Bool = false) {
    self.defaults = defaults
    link = LinkModel(defaults: defaults)
    shortcuts = ShortcutModel(defaults: defaults)
    preferences = Preferences(defaults: defaults, key: "panel.options")
    options = preferences.read(or: PanelOptions())
    shouldRestore = launch && options.startup == .restore
    shortcuts.perform = { [weak self] action in self?.handleShortcut(action) }
    link.canMirror = { [weak self] in
      guard let self, shortcuts.brightnessKeys else { return false }
      return screens.lazy.filter { !$0.identity.isVirtual }.prefix(2).count == 2
    }
    link.mirror = { [weak self] in self?.toggleMirroring() }
    link.media = { [weak self] in self?.handleMedia($0, pressed: $1, remote: $2) ?? false }
    link.levels = { [weak self] in
      guard let self, let display = screens.first(where: { $0.id == CGMainDisplayID() }) else {
        return nil
      }
      poll()
      guard let brightness = display.values[.brightness] else { return nil }
      return .levels(
        brightness: brightness, contrast: display.values[.contrast],
        volume: display.values[.volume] ?? audio.volume)
    }
    link.adjust = { [weak self] control, amount in
      guard let self, let display = screens.first(where: { $0.id == CGMainDisplayID() }) else {
        return
      }
      if control == .volume && display.values[.volume] == nil {
        volume(amount)
      } else {
        display.change(control, amount)
      }
    }
    waitingForMenu = launch && options.startup == .wait
    if !waitingForMenu { refresh() }
    let workspace = NSWorkspace.shared.notificationCenter
    for (pause, resume) in [
      (NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification),
      (NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification),
      (
        NSWorkspace.sessionDidResignActiveNotification,
        NSWorkspace.sessionDidBecomeActiveNotification
      ),
    ] {
      subscriptions.append(
        workspace.addObserver(forName: pause, object: nil, queue: .main) { [weak self] _ in
          MainActor.assumeIsolated {
            guard let self else { return }
            self.suspensions.insert(pause)
            self.refreshTask?.cancel()
            for screen in self.screens { screen.suspendDimming() }
          }
        })
      subscriptions.append(
        workspace.addObserver(forName: resume, object: nil, queue: .main) { [weak self] _ in
          MainActor.assumeIsolated {
            guard let self else { return }
            self.suspensions.remove(pause)
            guard self.suspensions.isEmpty else { return }
            if !self.waitingForMenu { self.refresh() }
            for screen in self.screens { screen.resumeDimming() }
          }
        })
    }
    for event in [
      NSApplication.didChangeScreenParametersNotification, NSScreen.colorSpaceDidChangeNotification,
    ] {
      subscriptions.append(
        NotificationCenter.default.addObserver(forName: event, object: nil, queue: .main) {
          [weak self] _ in
          Task { @MainActor in if self?.waitingForMenu == false { self?.refresh() } }
        })
    }
  }

  func refresh() {
    waitingForMenu = false
    guard suspensions.isEmpty else { return }
    refreshTask?.cancel()
    let old = screens
    let displays = Mirroring.displays()
    let peers = Dictionary(grouping: displays) { source in
      let id = source.displayID
      return [CGDisplayVendorNumber(id), CGDisplayModelNumber(id), CGDisplaySerialNumber(id)]
    }
    let duplicates = Set(peers.values.filter { $0.count > 1 }.flatMap { $0.map(\.displayID) })
    let next = displays.compactMap { source -> Screen? in
      guard
        let candidate = Screen(
          screen: source.host, hardware: bus, defaults: defaults,
          displayID: source.displayID, productName: source.name,
          duplicateSerial: duplicates.contains(source.displayID))
      else {
        return nil
      }
      if let current = old.first(where: { $0.canReuse(for: candidate) }) {
        current.attach(source.host, resolution: candidate.resolution)
        current.updateNative()
        return current
      }
      return candidate
    }
    for removed in old where !next.contains(where: { $0 === removed }) { removed.stop() }
    screens = next
    for screen in next { screen.smoothBrightness = options.smoothBrightness }
    audio = OutputAudio()
    let external = screens.filter { !$0.builtIn }.map(\.identity)
    probing = !external.isEmpty
    refreshTask = Task { [weak self, bus] in
      try? await Task.sleep(for: .milliseconds(250))
      guard !Task.isCancelled else { return }
      let revisions = self?.screens.map(\.brightnessRevision) ?? []
      let calibration = Dictionary(
        uniqueKeysWithValues: self?.screens.map { ($0.id, $0.ddc) } ?? [])
      let capabilities = await bus.probe(external, settings: calibration)
      guard !Task.isCancelled, let self else { return }
      for (screen, revision) in zip(screens, revisions) {
        screen.configure(capabilities[screen.id] ?? [:], probedAt: revision)
      }
      if shouldRestore {
        shouldRestore = false
        for screen in screens { screen.restoreLevels(includeVolume: options.restoreVolume) }
      }
      probing = false
    }
  }

  func toggleMirroring() {
    do {
      try Mirroring.toggle()
      error = nil
      refresh()
    } catch {
      self.error = error.localizedDescription
    }
  }

  func volume(_ value: Double) {
    let device = OutputAudio()
    if device.id != audio.id || !device.setVolume(value) {
      error = "Audio output changed or volume is unavailable."
    } else if value > 0 && device.muted == true {
      _ = device.setMute(false)
    }
    audio = OutputAudio()
  }

  func mute() {
    let device = OutputAudio()
    if let muted = device.muted, device.id == audio.id { _ = device.setMute(!muted) }
    audio = OutputAudio()
  }

  func poll() {
    let latest = OutputAudio()
    if latest != audio { audio = latest }
    for screen in screens { screen.updateNative() }
  }
}
