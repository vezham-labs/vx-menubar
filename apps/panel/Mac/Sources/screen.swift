import AppKit
import DisplayKit

struct BrightnessPreference {
  private let key: String
  private let defaults: UserDefaults

  init(identity: ScreenIdentity, vendor: UInt32, model: UInt32, defaults: UserDefaults) {
    let device: String
    if identity.serial != 0 {
      device = "serial-\(identity.serial)"
    } else if let location = identity.location, !location.isEmpty {
      device = "port-\(location)"
    } else {
      device = "display-\(identity.id)"
    }
    key = "brightness.switchPoint.\(vendor).\(model).\(device)"
    self.defaults = defaults
  }

  var scale: BrightnessScale {
    get {
      guard let percent = defaults.object(forKey: key) as? Int else { return BrightnessScale() }
      return BrightnessScale(percent: percent)
    }
    nonmutating set { defaults.set(newValue.percent, forKey: key) }
  }
}

@MainActor
final class Screen: ObservableObject, Identifiable {
  enum Mode: String {
    case apple = "Apple"
    case ddc = "DDC/CI"
    case gamma = "Software (Gamma)"
    case shade = "Software (Overlay)"

    var software: Bool { self == .gamma || self == .shade }
  }
  nonisolated let id: CGDirectDisplayID
  let identity: ScreenIdentity
  let name: String
  let builtIn: Bool
  @Published private(set) var resolution: String
  private var screen: NSScreen
  private let hardware: ExternalDisplays
  private let gamma: GammaDimming
  private var gammaFailed = false
  private var suspended = false
  @Published private var overlay: NSWindow?
  private var levels: [Control: Level] = [:]
  @Published private var pending: [Control: Task<Void, Never>] = [:]
  private let preference: BrightnessPreference
  @Published private(set) var scale: BrightnessScale
  @Published private(set) var softwareLevel = 1.0
  private(set) var brightnessRevision = 0
  var switchPoint: Int { scale.percent }
  var isCombined: Bool { mode == .ddc && !builtIn && switchPoint > 0 }
  var usingOverlay: Bool { overlay != nil }
  var modeLabel: String {
    guard isCombined else { return mode.rawValue }
    if softwareLevel < 1 { return usingOverlay ? "DDC/CI + Overlay" : "DDC/CI + Gamma" }
    return "DDC/CI + Software"
  }
  @Published var mode: Mode
  @Published var values: [Control: Double] = [:]
  @Published var problem: String?
  @Published var preferSoftware = false
  var hasPending: Bool { values[.brightness] == nil || !pending.isEmpty }
  var hardwareMode: Mode? {
    appleLevel != nil ? .apple : (levels[.brightness] == nil ? nil : .ddc)
  }

  private var softwareMode: Mode {
    guard !gammaFailed, !identity.isVirtual, CGDisplayIsInMirrorSet(id) == 0,
      gamma.isAvailable
    else { return .shade }
    return .gamma
  }

  private var appleLevel: Double?

  init?(screen: NSScreen, hardware: ExternalDisplays, defaults: UserDefaults = .standard) {
    guard let id = screen.cgDirectDisplayID else { return nil }
    self.id = id
    gamma = GammaDimming(display: id)
    name = screen.localizedName
    identity = ApplePanel.identity(id, name: name)
    builtIn = CGDisplayIsBuiltin(id) != 0
    preference = BrightnessPreference(
      identity: identity, vendor: CGDisplayVendorNumber(id), model: CGDisplayModelNumber(id),
      defaults: defaults)
    scale = builtIn ? BrightnessScale(percent: 0) : preference.scale
    let size = CGDisplayCopyDisplayMode(id)
    resolution = "\(size?.pixelWidth ?? 0) × \(size?.pixelHeight ?? 0)"
    self.screen = screen
    self.hardware = hardware
    appleLevel = ApplePanel.brightness(id)
    mode = .apple
    if appleLevel == nil { mode = softwareMode }
    // vx-bot/NOTE: Wait for the initial DDC probe before accepting relative brightness changes.
    if let appleLevel {
      values[.brightness] = appleLevel
    } else if builtIn {
      values[.brightness] = 1
    }
  }

  func attach(_ updated: NSScreen, resolution: String) {
    if self.resolution != resolution { self.resolution = resolution }
    screen = updated
    overlay?.setFrame(updated.frame, display: true)
  }

  func updateNative() {
    if !suspended, softwareLevel < 1, overlay == nil, !gamma.isApplied {
      useOverlay(softwareLevel)
    }
    if mode == .apple, let value = ApplePanel.brightness(id) {
      appleLevel = value
      if values[.brightness] != value { values[.brightness] = value }
    }
  }

  func configure(_ capabilities: [Control: Level], probedAt revision: Int? = nil) {
    // vx-bot/NOTE: A bus probe can finish after a drag. Keep the newer hardware position.
    let keepBrightness =
      pending[.brightness] != nil || (revision != nil && revision != brightnessRevision)
    let brightness = levels[.brightness]
    levels = capabilities
    if keepBrightness { levels[.brightness] = brightness }
    for key in [Control.contrast, .volume, .mute] where pending[key] == nil {
      values[key] = levels[key].map { key == .mute ? ($0.current == 1 ? 1 : 0) : $0.fraction }
    }
    if !keepBrightness { selectMode() }
  }

  func setSwitchPoint(_ percent: Int) {
    guard mode == .ddc, !builtIn, !hasPending, let level = levels[.brightness] else { return }
    let updated = BrightnessScale(percent: percent)
    guard updated != scale else { return }
    if updated.percent == 0 && !dim(1) { return }
    scale = updated
    preference.scale = updated
    // vx-bot/NOTE: Moving the boundary moves the thumb, leaving the physical output alone.
    values[.brightness] = scale.position(hardware: level.fraction, software: softwareLevel)
  }

  func selectMode() {
    guard pending[.brightness] == nil else { return }
    let target = preferSoftware ? softwareMode : (hardwareMode ?? softwareMode)
    if target == mode && mode.software && values[.brightness] != nil { return }
    if target == .ddc, let level = levels[.brightness] {
      if level.current > 0 || switchPoint == 0 {
        guard dim(1) else { return }
      }
      mode = .ddc
      values[.brightness] = scale.position(hardware: level.fraction, software: softwareLevel)
      return
    }
    if target.software {
      mode = target
      values[.brightness] = softwareLevel
      if softwareLevel < 1 { dim(softwareLevel) }
    } else if dim(1) {
      mode = target
      values[.brightness] = appleLevel ?? 1
    }
  }

  func suspendDimming() {
    suspended = true
    pending.removeValue(forKey: .brightness)?.cancel()
    _ = restoreSoftware()
  }

  func resumeDimming() {
    guard suspended else { return }
    suspended = false
    gammaFailed = false
    if mode.software { mode = softwareMode }
    if softwareLevel < 1 { dim(softwareLevel) }
  }

  private func restoreSoftware() -> Bool {
    clearOverlay()
    guard gamma.restore() else {
      problem = "Couldn’t restore display colors. Try Remove dimming again."
      return false
    }
    return true
  }

  @discardableResult
  private func dim(_ value: Double) -> Bool {
    guard !suspended else { return false }
    if value >= 1 {
      guard restoreSoftware() else { return false }
      softwareLevel = 1
      if gammaFailed {
        gammaFailed = false
        if mode.software { mode = softwareMode }
      }
      return true
    }
    let useGamma = !gammaFailed && !identity.isVirtual && CGDisplayIsInMirrorSet(id) == 0
    if useGamma && gamma.set(value) {
      clearOverlay()
      if mode.software { mode = .gamma }
    } else if !useOverlay(value) {
      return false
    }
    softwareLevel = value
    return true
  }

  @discardableResult
  private func useOverlay(_ value: Double) -> Bool {
    // vx-bot/NOTE: Never darken a display twice if its original table couldn't be restored.
    guard gamma.restore() else {
      problem = "Couldn’t reset gamma. Try Remove dimming."
      return false
    }
    gammaFailed = true
    if mode.software { mode = .shade }
    if overlay == nil {
      let window = NSWindow(
        contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
      window.backgroundColor = .black
      window.ignoresMouseEvents = true
      window.isOpaque = false
      window.hasShadow = false
      window.isReleasedWhenClosed = false
      window.hidesOnDeactivate = false
      window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)
      window.collectionBehavior = [
        .canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle,
      ]
      overlay = window
    }
    overlay?.alphaValue = 0.85 * (1 - value)
    overlay?.orderFrontRegardless()
    return true
  }

  private func clearOverlay() {
    guard let overlay else { return }
    overlay.orderOut(nil)
    self.overlay = nil
  }

  func stop() {
    for task in pending.values { task.cancel() }
    pending.removeAll()
    suspendDimming()
  }

  private func requestBrightness(_ position: Double) {
    guard pending[.brightness] == nil, let level = levels[.brightness] else { return }
    let next = scale.levels(at: position)
    if level.scaled(next.hardware) == level.current {
      if !dim(next.software) { reflectBrightness(level) }
      return
    }
    pending[.brightness] = Task { [weak self] in await self?.writeBrightness() }
  }

  private func reflectBrightness(_ level: Level) {
    values[.brightness] = scale.position(hardware: level.fraction, software: softwareLevel)
  }

  // vx-bot/NOTE: Keep one write in flight. A drag can cross the threshold or reverse while
  // the monitor responds. Always use the latest thumb position after awaiting the bus.
  private func writeBrightness() async {
    defer { if !Task.isCancelled { pending[.brightness] = nil } }
    while !Task.isCancelled, let level = levels[.brightness], let position = values[.brightness] {
      let next = scale.levels(at: position)
      let target = level.scaled(next.hardware)
      if level.current == target {
        if !dim(next.software) { reflectBrightness(level) }
        return
      }
      let prior = softwareLevel
      if target > 0 && prior < 1 && !dim(1) {
        reflectBrightness(level)
        return
      }
      let success = await hardware.set(id, control: .brightness, value: target)
      guard !Task.isCancelled else { return }
      guard success else {
        if prior < 1 { dim(prior) }
        reflectBrightness(level)
        problem = "Monitor did not respond. Check DDC/CI and refresh."
        return
      }
      levels[.brightness] = Level(current: target, maximum: level.maximum)
    }
  }

  func change(_ key: Control, _ input: Double) {
    guard !suspended, let previous = values[key], input.isFinite else { return }
    let value = max(0, min(1, input))
    problem = nil
    values[key] = value
    if key == .brightness {
      switch mode {
      case .apple:
        if ApplePanel.set(id, to: value) {
          appleLevel = value
        } else {
          values[key] = previous
          problem = "Brightness unavailable. Try software dimming."
        }
        return
      case .gamma, .shade:
        if !dim(value) { values[key] = previous }
        return
      case .ddc:
        brightnessRevision += 1
        requestBrightness(value)
        return
      }
    }
    guard let level = levels[key] else {
      values[key] = previous
      return
    }
    let target = key == .mute ? UInt16(value > 0 ? 1 : 2) : level.scaled(value)
    pending[key]?.cancel()
    pending[key] = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(45))
      guard !Task.isCancelled, let self else { return }
      let success = await hardware.set(id, control: key, value: target)
      guard !Task.isCancelled else { return }
      pending[key] = nil
      if !success {
        values[key] = key == .mute ? (level.current == 1 ? 1 : 0) : level.fraction
        problem = "Monitor did not respond. Check DDC/CI and refresh."
      } else {
        levels[key] = Level(current: target, maximum: level.maximum)
      }
    }
  }
}
