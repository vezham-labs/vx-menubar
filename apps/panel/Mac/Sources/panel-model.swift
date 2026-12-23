import AppKit
import DisplayKit
import LinkKit
import SwiftUI

@MainActor
final class PanelModel: ObservableObject {
  @Published var screens: [Screen] = []
  private var audioPoll: Task<Void, Never>?
  private var audioRevision: UInt64 = 0
  @Published var audio = OutputAudio() {
    didSet {
      audioRevision &+= 1
      if oldValue.id != audio.id || oldValue.name != audio.name {
        remoteControls.detach(.output(oldValue.id, oldValue.name))
      }
    }
  }
  private var remoteControls = RemoteControls()
  @Published var probing = false
  @Published var error: String?
  @Published var showLink = false
  private let bus = ExternalDisplays()
  private var refreshTask: Task<Void, Never>?
  private var subscriptions: [NSObjectProtocol] = []
  private var suspensions = Set<Notification.Name>()

  let totals: PulseTotals
  let clean = CleanModel()
  let pulse = PulseModel()
  let cleaner = PulseScreen()
  let alerts = PulseAlerts()
  let lag = PulseLowLag()
  let lidOverride = PulseLidOverride()
  var togglePulse: () -> Void = {}
  var openPulseDashboard: () -> Void = {}
  var closeMenu: () -> Void = {}
  private let layoutPreferences: Preferences<PulseLayout>
  @Published var pulseLayout: PulseLayout {
    didSet { layoutPreferences.write(pulseLayout) }
  }
  private let pulsePreferences: Preferences<PulseOptions>
  @Published var pulseOptions: PulseOptions {
    didSet { pulsePreferences.write(pulseOptions) }
  }

  func toggleAwake() {
    if pulse.tools.sessionActive {
      pulse.tools.shutdown()
    } else {
      pulse.tools.begin(pulseOptions.mode, duration: pulseOptions.duration)
    }
  }

  func toggleCleaning() {
    if cleaner.active {
      cleaner.stop()
      return
    }
    guard link.controllingID == nil, link.receivingID == nil else {
      error = "Return control to this Mac before starting Clean Screen."
      return
    }
    closeMenu()
    cleaner.start(for: pulseOptions.cleaning)
  }
  let link: LinkModel
  let shortcuts: ShortcutModel
  var openPreferences: () -> Void = {}
  private let defaults: UserDefaults
  private let colorPreferences: Preferences<NetworkColors>
  @Published var networkColors: NetworkColors {
    didSet { colorPreferences.write(networkColors) }
  }
  private static let speedKey = "panel.showNetworkSpeed"
  @Published var showNetworkSpeed: Bool {
    didSet { defaults.set(showNetworkSpeed, forKey: Self.speedKey) }
  }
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
    totals = PulseTotals(defaults: defaults)
    layoutPreferences = Preferences(defaults: defaults, key: "pulse.layout")
    pulseLayout = layoutPreferences.read(or: .stacked)
    pulsePreferences = Preferences(defaults: defaults, key: "pulse.options")
    pulseOptions = pulsePreferences.read(or: PulseOptions())
    colorPreferences = Preferences(defaults: defaults, key: "panel.networkColors")
    networkColors = colorPreferences.read(or: NetworkColors())
    showNetworkSpeed = defaults.object(forKey: Self.speedKey) as? Bool ?? true
    link = LinkModel(defaults: defaults)
    shortcuts = ShortcutModel(defaults: defaults)
    preferences = Preferences(defaults: defaults, key: "panel.options")
    options = preferences.read(or: PanelOptions())
    shouldRestore = launch && options.startup == .restore
    pulse.tools.onNotice = { [weak self] body in self?.alerts.awakeChanged(body) }
    cleaner.onActivity = { [weak self] in self?.link.setCleaningScreen($0) }
    clean.onFinished = { [weak self] summary in
      guard let amount = summary.cleanedSpace else { return }
      self?.totals.recordClean(bytes: amount.bytes, partial: amount.partial)
    }
    shortcuts.perform = { [weak self] action in self?.handleShortcut(action) }
    link.recordingShortcut = { [weak self] in self?.shortcuts.recording != nil }
    link.canMirror = { [weak self] in
      guard let self, shortcuts.brightnessKeys else { return false }
      return screens.lazy.filter { !$0.identity.isVirtual }.prefix(2).count == 2
    }
    link.mirror = { [weak self] in self?.toggleMirroring() }
    link.media = { [weak self] in self?.handleMedia($0, pressed: $1, remote: $2) ?? false }
    link.levels = { [weak self] in self?.remoteLevels() ?? [] }
    link.adjust = { [weak self] id, control, amount in
      self?.adjustRemote(id, control: control, amount: amount)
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
            self.audioRevision &+= 1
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
    for removed in old where !next.contains(where: { $0 === removed }) {
      remoteControls.detach(.display(ObjectIdentifier(removed)))
      removed.stop()
    }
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
    if device.id != audio.id || device.name != audio.name || !device.setVolume(value) {
      error = "Audio output changed or volume is unavailable."
    } else if value > 0 && device.muted == true {
      _ = device.setMute(false)
    }
    audio = OutputAudio()
  }

  func mute() { setMute(nil) }

  private func setMute(_ requested: Bool?) {
    let device = OutputAudio()
    if let muted = device.muted, device.id == audio.id, device.name == audio.name {
      let desired = requested ?? !muted
      if desired != muted { _ = device.setMute(desired) }
    }
    audio = OutputAudio()
  }

  private func remoteLevels() -> [RemoteLevels] {
    guard suspensions.isEmpty else { return [] }
    if waitingForMenu { refresh() }
    poll()
    var sources = screens.map {
      RemoteControls.Source(display: $0, name: $0.name, values: $0.values)
    }
    sources.append(
      .init(output: audio.id, name: audio.name, volume: audio.volume, muted: audio.muted))
    return remoteControls.levels(sources)
  }

  private func adjustRemote(_ id: String, control: Control, amount: Double) {
    guard suspensions.isEmpty, !waitingForMenu,
      let target = remoteControls.resolve(id, control: control, amount: amount)
    else { return }
    switch target {
    case .display(let attachment):
      guard let screen = screens.first(where: { ObjectIdentifier($0) == attachment }),
        CGDisplayIsOnline(screen.id) != 0,
        ApplePanel.identity(screen.id, name: screen.identity.name) == screen.identity
      else { return }
      screen.change(control, amount)
    case .output(let device, let name):
      guard audio.id == device, audio.name == name else { return }
      switch control {
      case .volume: volume(amount)
      case .mute: setMute(amount == 1)
      default: break
      }
    }
  }

  func poll() {
    guard suspensions.isEmpty else { return }
    pollAudio()
    for screen in screens { screen.updateNative() }
  }

  // vx-bot/NOTE: CoreAudio property reads can wait for another process. Never
  // let the periodic refresh block Link input or overwrite a newer key press.
  @concurrent private static func readAudio() async -> OutputAudio { OutputAudio() }

  @discardableResult
  func pollAudio(
    read: @escaping @Sendable () async -> OutputAudio = PanelModel.readAudio
  ) -> Task<Void, Never> {
    if let audioPoll { return audioPoll }
    let revision = audioRevision
    let task = Task { @MainActor [weak self] in
      let latest = await read()
      guard let self else { return }
      defer { self.audioPoll = nil }
      guard self.audioRevision == revision, self.suspensions.isEmpty,
        !Task.isCancelled, latest != self.audio
      else { return }
      self.audio = latest
      self.link.publishLevels()
    }
    audioPoll = task
    return task
  }
}
