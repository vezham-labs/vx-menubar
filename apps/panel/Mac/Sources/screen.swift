import AppKit
import DisplayKit

protocol MonitorWriter: Sendable {
  func set(_ id: UInt32, control: Control, value: UInt16) async -> Bool
}

extension ExternalDisplays: MonitorWriter {}

struct BrightnessPreference {
  fileprivate let key: String
  private let defaults: UserDefaults

  init(
    identity: ScreenIdentity, vendor: UInt32, model: UInt32, defaults: UserDefaults,
    duplicateSerial: Bool = false
  ) {
    // vx-bot/NOTE: Some monitors report the same factory serial. Keep using the port
    // even after one disconnects so its calibration never reaches the other unit.
    let duplicateKey = "panel.duplicate.\(vendor).\(model).\(identity.serial)"
    if duplicateSerial && identity.serial != 0 { defaults.set(true, forKey: duplicateKey) }
    let device: String
    if identity.serial != 0 && !defaults.bool(forKey: duplicateKey) {
      device = "serial-\(identity.serial)"
    } else if let location = identity.location, !location.isEmpty {
      device = "serial-\(identity.serial)-port-\(location)"
    } else {
      device = "serial-\(identity.serial)-display-\(identity.id)"
    }
    key = "brightness.switchPoint.\(vendor).\(model).\(device)"
    self.defaults = defaults
  }

  func store<T: Codable>(_ field: String) -> Preferences<T> {
    Preferences(defaults: defaults, key: "\(key).\(field)")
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
  var name: String {
    profile.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      ? identity.name : profile.name
  }
  var audioName: String { profile.audioName.isEmpty ? identity.name : profile.audioName }
  let builtIn: Bool
  @Published private(set) var resolution: String
  private var screen: NSScreen
  private let hardware: any MonitorWriter
  private let gamma: GammaDimming
  private var gammaFailed = false
  private var suspended = false
  @Published private(set) var usingOverlay = false
  private var mirrored: Bool
  private var groupID: CGDirectDisplayID
  private static func isMirrored(_ id: CGDirectDisplayID) -> Bool {
    CGDisplayIsInMirrorSet(id) != 0 || CGDisplayIsInHWMirrorSet(id) != 0
      || Mirroring.group(for: id) != id
  }
  var smoothBrightness = true
  private var sound: MonitorSound?
  // vx-bot/NOTE: A rejected slider request must never become the next unmute level.
  private var confirmedAudibleVolume: Double?
  @Published private(set) var ddc: DDCSettings
  @Published private var applyingCalibration = false
  private var levels: [Control: Level] = [:]
  @Published private var pending: [Control: Task<Void, Never>] = [:]
  private let preference: BrightnessPreference
  @Published private(set) var scale: BrightnessScale
  @Published private(set) var softwareLevel = 1.0
  private(set) var brightnessRevision = 0
  var switchPoint: Int { scale.percent }
  var isCombined: Bool { mode == .ddc && !builtIn && switchPoint > 0 }
  var modeLabel: String {
    guard isCombined else { return mode.rawValue }
    if softwareLevel < 1 { return usingOverlay ? "DDC/CI + Overlay" : "DDC/CI + Gamma" }
    return "DDC/CI + Software"
  }
  @Published var mode: Mode
  @Published var values: [Control: Double] = [:]
  @Published var problem: String?
  @Published var profile: DisplayProfile {
    didSet {
      preference.store("profile").write(profile)
      if oldValue.forceOverlay != profile.forceOverlay || oldValue.allowBlack != profile.allowBlack
      {
        gammaFailed = false
        if mode.software { mode = softwareMode }
        if !suspended && softwareLevel < 1 {
          // vx-bot/NOTE: Changing the floor should never black out a visible display.
          let gain = oldValue.allowBlack ? softwareLevel : 0.15 + 0.85 * softwareLevel
          let next = profile.allowBlack ? gain : max(0, (gain - 0.15) / 0.85)
          if dim(next) {
            values[.brightness] = appliedBrightness
            rememberBrightness()
          }
        }
      }
    }
  }
  private var saved: SavedLevels {
    didSet { preference.store("levels").write(saved) }
  }
  var preferSoftware: Bool {
    get { profile.preferSoftware }
    set { profile.preferSoftware = newValue }
  }
  var isConfiguring: Bool { applyingCalibration || values[.brightness] == nil }
  var hasPending: Bool { isConfiguring || !pending.isEmpty }
  var hardwareMode: Mode? {
    appleLevel != nil ? .apple : (levels[.brightness] == nil ? nil : .ddc)
  }

  private var softwareMode: Mode {
    guard !profile.forceOverlay, !gammaFailed, !identity.isVirtual, !mirrored,
      gamma.isAvailable
    else { return .shade }
    return .gamma
  }

  private var appleLevel: Double?

  convenience init?(
    screen: NSScreen, hardware: any MonitorWriter, defaults: UserDefaults = .standard,
    displayID: CGDirectDisplayID? = nil, productName: String? = nil, duplicateSerial: Bool = false
  ) {
    guard let id = displayID ?? screen.cgDirectDisplayID else { return nil }
    let identity = ApplePanel.identity(id, name: productName ?? screen.localizedName)
    let preference = BrightnessPreference(
      identity: identity, vendor: CGDisplayVendorNumber(id), model: CGDisplayModelNumber(id),
      defaults: defaults, duplicateSerial: duplicateSerial)
    let size = CGDisplayCopyDisplayMode(id)
    self.init(
      screen: screen, hardware: hardware, gamma: GammaDimming(display: id),
      identity: identity, preference: preference, builtIn: CGDisplayIsBuiltin(id) != 0,
      appleLevel: ApplePanel.brightness(id), mirrored: Self.isMirrored(id),
      groupID: Mirroring.group(for: id),
      resolution: "\(size?.pixelWidth ?? 0) × \(size?.pixelHeight ?? 0)")
  }

  init(
    screen: NSScreen, hardware: any MonitorWriter, gamma: GammaDimming,
    identity: ScreenIdentity, preference: BrightnessPreference, builtIn: Bool,
    appleLevel: Double?, mirrored: Bool, groupID: CGDirectDisplayID, resolution: String
  ) {
    self.screen = screen
    self.hardware = hardware
    self.gamma = gamma
    self.identity = identity
    self.id = identity.id
    self.preference = preference
    self.builtIn = builtIn
    self.appleLevel = appleLevel
    self.mirrored = mirrored
    self.groupID = groupID
    self.resolution = resolution
    ddc = preference.store("ddc").read(or: DDCSettings())
    profile = preference.store("profile").read(or: DisplayProfile())
    saved = preference.store("levels").read(or: SavedLevels())
    scale = builtIn ? BrightnessScale(percent: 0) : preference.scale
    mode = .apple
    if appleLevel == nil || preferSoftware { mode = softwareMode }
    // vx-bot/NOTE: Wait for the initial DDC probe before accepting relative brightness changes.
    if preferSoftware {
      values[.brightness] = 1
    } else if let appleLevel {
      values[.brightness] = appleLevel
    } else if builtIn {
      values[.brightness] = 1
    }
  }

  func canReuse(for other: Screen) -> Bool {
    identity == other.identity && preference.key == other.preference.key
  }

  func attach(_ updated: NSScreen, resolution: String) {
    if self.resolution != resolution { self.resolution = resolution }
    screen = updated
    let nextGroup = Mirroring.group(for: id)
    let nextMirror = Self.isMirrored(id)
    if nextMirror != mirrored || nextGroup != groupID {
      mirrored = nextMirror
      groupID = nextGroup
      gammaFailed = false
      if !suspended && softwareLevel < 1 { dim(softwareLevel) }
      if mode.software { mode = softwareMode }
    } else if usingOverlay {
      updateShade(softwareLevel)
    }
  }

  func updateNative() {
    if !suspended, softwareLevel < 1, !usingOverlay, !gamma.isApplied {
      useOverlay(softwareLevel)
    }
    if pending[.brightness] == nil, mode == .apple, let value = ApplePanel.brightness(id) {
      appleLevel = value
      if values[.brightness] != value { values[.brightness] = value }
    }
  }

  func reading(_ key: Control) -> Level? { levels[key] }

  func applyCalibration(_ settings: DDCSettings) {
    guard !hasPending, Control.allCases.allSatisfy({ settings.validationError(for: $0) == nil })
    else { return }
    applyingCalibration = true
    ddc = settings
    preference.store("ddc").write(settings)
  }

  func configure(_ capabilities: [Control: Level], probedAt revision: Int? = nil) {
    // vx-bot/NOTE: A bus probe can finish after a drag. Keep the newer hardware position.
    let keepBrightness =
      pending[.brightness] != nil || (revision != nil && revision != brightnessRevision)
    applyingCalibration = false
    let previous = levels
    levels = capabilities
    if keepBrightness { levels[.brightness] = previous[.brightness] }
    if pending[.contrast] == nil {
      values[.contrast] = levels[.contrast]?.fraction
    } else {
      levels[.contrast] = previous[.contrast]
    }
    if pending[.volume] == nil && pending[.mute] == nil {
      refreshSound()
    } else {
      levels[.volume] = previous[.volume]
      levels[.mute] = previous[.mute]
    }
    if !keepBrightness { selectMode() }
  }

  func restoreLevels(includeVolume: Bool) {
    guard !hasPending else { return }
    let level: Double?
    switch mode {
    case .apple: level = saved.brightness
    case .ddc: level = saved.position(for: scale)
    case .gamma, .shade:
      level = preferSoftware || hardwareMode == nil && saved.hardware == nil ? saved.software : nil
    }
    // vx-bot/NOTE: Never restore a black screen automatically at launch.
    if let level, levels[.brightness]?.isAssumed != true, level > 0 || !profile.allowBlack {
      change(.brightness, level)
    }
    if let contrast = saved.contrast, levels[.contrast]?.isAssumed != true {
      change(.contrast, contrast)
    }
    if includeVolume, levels[.volume]?.isAssumed != true, levels[.mute]?.isAssumed != true {
      let actions = saved.audioRestore(
        hasVolume: values[.volume] != nil, hasMute: values[.mute] != nil)
      for (control, amount) in actions { change(control, amount) }
    }
  }

  private func rememberBrightness() {
    var updated = saved
    switch mode {
    case .apple: updated.brightness = appleLevel
    case .ddc: updated.hardware = levels[.brightness]?.fraction
    case .gamma, .shade: updated.hardware = nil
    }
    updated.software = softwareLevel
    saved = updated
  }

  func setSwitchPoint(_ percent: Int) {
    guard mode == .ddc, !builtIn, !hasPending, let level = levels[.brightness] else { return }
    let updated = BrightnessScale(percent: percent)
    guard updated != scale else { return }
    if updated.percent == 0 && !dim(1) { return }
    scale = updated
    preference.scale = updated
    rememberBrightness()
    // vx-bot/NOTE: Moving the boundary moves the thumb, leaving the physical output alone.
    values[.brightness] = scale.position(hardware: level.fraction, software: softwareLevel)
  }

  func selectMode() {
    guard pending[.brightness] == nil else { return }
    let target = preferSoftware ? softwareMode : (hardwareMode ?? softwareMode)
    if target == mode && mode.software && values[.brightness] != nil { return }
    if target == .ddc, let level = levels[.brightness] {
      if level.fraction > 0 || switchPoint == 0 {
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
    if pending[.brightness] != nil { values[.brightness] = appliedBrightness }
    for task in pending.values { task.cancel() }
    pending.removeAll()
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
    let useGamma =
      !profile.forceOverlay && !gammaFailed && !identity.isVirtual
      && !mirrored
    if useGamma && gamma.set(value, allowBlack: profile.allowBlack) {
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
    usingOverlay = true
    updateShade(value)
    return true
  }

  private func updateShade(_ value: Double) {
    ShadeCoordinator.shared.update(
      owner: id, group: groupID, host: screen,
      opacity: (profile.allowBlack ? 1 : 0.85) * (1 - value))
  }

  private func clearOverlay() {
    guard usingOverlay else { return }
    ShadeCoordinator.shared.remove(owner: id)
    usingOverlay = false
  }

  func stop() {
    suspendDimming()
  }

  private var appliedBrightness: Double {
    switch mode {
    case .apple: return appleLevel ?? 1
    case .gamma, .shade: return softwareLevel
    case .ddc:
      return scale.position(hardware: levels[.brightness]?.fraction ?? 0, software: softwareLevel)
    }
  }

  private func requestBrightness() {
    brightnessRevision += 1
    guard pending[.brightness] == nil else { return }
    pending[.brightness] = Task { [weak self] in await self?.writeBrightness() }
  }

  private func writeBrightness() async {
    defer { if !Task.isCancelled { pending[.brightness] = nil } }
    var position = appliedBrightness
    while !Task.isCancelled, let target = values[.brightness] {
      let step = BrightnessRamp.next(
        from: position, to: target, boundary: isCombined ? scale.threshold : nil,
        smooth: smoothBrightness && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
      let start = ContinuousClock.now
      let revision = brightnessRevision
      let success = await applyBrightness(step)
      guard !Task.isCancelled else { return }
      if !success {
        // vx-bot/NOTE: Only roll back the request that failed. A newer drag starts at the confirmed level.
        if revision != brightnessRevision {
          position = appliedBrightness
          problem = nil
          continue
        }
        values[.brightness] = appliedBrightness
        return
      }
      position = step
      if position == values[.brightness] {
        rememberBrightness()
        return
      }
      try? await Task.sleep(until: start.advanced(by: .milliseconds(16)), clock: .continuous)
    }
  }

  private func applyBrightness(_ position: Double) async -> Bool {
    switch mode {
    case .apple:
      guard ApplePanel.set(id, to: position) else {
        problem = "Brightness unavailable. Try software dimming."
        return false
      }
      appleLevel = position
      return true
    case .gamma, .shade: return dim(position)
    case .ddc:
      guard let level = levels[.brightness] else { return false }
      let next = level.brightness(at: position, scale: scale)
      let raw = next.hardware
      if raw == level.current { return dim(next.software) }
      let prior = softwareLevel
      if prior < 1 && !dim(1) { return false }
      guard await hardware.set(id, control: .brightness, value: raw) else {
        guard !Task.isCancelled else { return false }
        if prior < 1 { dim(prior) }
        problem = "Monitor did not respond. Check DDC/CI and refresh."
        return false
      }
      guard !Task.isCancelled else { return false }
      levels[.brightness] = level.replacing(current: raw)
      // vx-bot/NOTE: A newer drag may have reversed while the monitor was responding.
      if next.software < 1, (values[.brightness] ?? 1) < scale.threshold {
        return dim(next.software)
      }
      return true
    }
  }

  private func refreshSound() {
    // vx-bot/NOTE: Disabling the mute command still permits silence via speaker volume.
    if let volume = levels[.volume], levels[.mute] != nil || volume.scaled(0) == 0 {
      let state = MonitorSound(
        volume: volume.fraction,
        muted: levels[.mute].map { $0.current == 1 },
        lastAudible: confirmedAudibleVolume ?? saved.audibleVolume ?? 0.0625)
      sound = state
      confirmedAudibleVolume = state.lastAudible
      values[.volume] = state.muted ? 0 : state.volume
      values[.mute] = state.muted ? 1 : 0
    } else {
      sound = nil
      confirmedAudibleVolume = nil
      values[.volume] = levels[.volume]?.fraction
      values[.mute] = levels[.mute].map { $0.current == 1 ? 1 : 0 }
    }
  }

  private func requestSound(_ key: Control, _ value: Double) {
    guard var state = sound else { return }
    state.adjust(key, to: value, nativeMute: levels[.mute] != nil)
    sound = state
    values[.volume] = state.muted ? 0 : state.volume
    values[.mute] = state.muted ? 1 : 0
    guard pending[.volume] == nil else { return }
    pending[.volume] = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(35))
      guard let self, !Task.isCancelled else { return }
      defer { if !Task.isCancelled { pending[.volume] = nil } }
      while !Task.isCancelled, let volume = levels[.volume], let requested = sound {
        let mute = levels[.mute]
        let actual = MonitorSound(volume: volume.fraction, muted: mute.map { $0.current == 1 })
        let changes = requested.writes(from: actual, nativeMute: mute != nil)
        for (control, value) in changes {
          guard !Task.isCancelled else { return }
          if requested != sound { break }
          guard await writeControl(control, value) else {
            guard !Task.isCancelled else { return }
            // vx-bot/NOTE: Recompute from confirmed levels if the user changed volume or mute mid-write.
            if requested != sound {
              problem = nil
              break
            }
            refreshSound()
            return
          }
        }
        if requested == sound {
          confirmedAudibleVolume = requested.lastAudible
          var updated = saved
          updated.audibleVolume = requested.lastAudible
          updated.muted = requested.muted
          saved = updated
          return
        }
      }
    }
  }

  private func writeControl(_ key: Control, _ value: Double) async -> Bool {
    guard let level = levels[key] else { return false }
    var target = key == .mute ? UInt16(value > 0 ? 1 : 2) : level.scaled(value)
    // vx-bot/NOTE: Fine volume steps can round to silence. Inverted profiles use zero for full volume.
    if key == .volume, value > 0, target == 0, level.scaled(0) == 0 { target = 1 }
    let success = await hardware.set(id, control: key, value: target)
    guard !Task.isCancelled else { return false }
    if success {
      levels[key] = level.replacing(current: target)
    } else {
      problem = "Couldn’t confirm the monitor setting. Check DDC/CI and refresh."
    }
    return success
  }

  func change(_ key: Control, _ input: Double) {
    guard !suspended, !applyingCalibration, values[key] != nil, input.isFinite else { return }
    let value = max(0, min(1, input))
    problem = nil
    values[key] = value
    if key == .brightness {
      requestBrightness()
    } else if (key == .volume || key == .mute) && sound != nil {
      requestSound(key, value)
    } else {
      pending[key]?.cancel()
      pending[key] = Task { [weak self] in
        try? await Task.sleep(for: .milliseconds(45))
        guard let self, !Task.isCancelled else { return }
        let success = await writeControl(key, value)
        guard !Task.isCancelled else { return }
        pending[key] = nil
        if success {
          switch key {
          case .contrast: saved.contrast = value
          case .volume:
            saved.audibleVolume = value
            if levels[.mute] == nil { saved.muted = nil }
          case .mute: saved.muted = value > 0
          case .brightness: break
          }
        }
        if !success, let level = levels[key] {
          values[key] = key == .mute ? (level.current == 1 ? 1 : 0) : level.fraction
        }
      }
    }
  }
}
