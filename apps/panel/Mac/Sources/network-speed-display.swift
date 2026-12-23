import AppKit

@MainActor
final class NetworkSpeedDisplay {
  private weak var button: NSStatusBarButton?
  private var sampling: Task<Void, Never>?
  var onCPU: ((Double?) -> Void)?
  private var currentMetrics: [PulseMetric] = []
  private var animating = false
  private var currentSpeed = false
  private var colors = NetworkColors()
  private var layout = PulseLayout.stacked
  private var lastSpeed: NetworkSpeed?
  private var lastSample: PulseMenuSample?

  init(button: NSStatusBarButton) {
    self.button = button
  }

  deinit { sampling?.cancel() }

  func setEnabled(
    _ enabled: Bool, metrics: [PulseMetric] = [], icon: Bool = true, animateIcon: Bool = false,
    colors: NetworkColors = NetworkColors(), layout: PulseLayout = .stacked
  ) {
    let selected = PulseMetric.selected(metrics)
    let text = enabled || !selected.isEmpty
    let animate = animateIcon && (icon || !text)
    let position: NSControl.ImagePosition = text ? (icon ? .imageTrailing : .noImage) : .imageOnly
    let styleChanged = self.colors != colors || self.layout != layout
    self.layout = layout
    self.colors = colors
    let positionChanged = button?.imagePosition != position
    if positionChanged { button?.imagePosition = position }
    guard currentSpeed != enabled || currentMetrics != selected || animating != animate else {
      if (positionChanged || styleChanged) && text { render() }
      return
    }
    currentSpeed = enabled
    currentMetrics = selected
    animating = animate
    sampling?.cancel()
    sampling = nil
    lastSpeed = nil
    lastSample = nil
    if !animate { onCPU?(nil) }
    if text {
      button?.cell?.usesSingleLineMode = false
      button?.cell?.wraps = true
      render()
    } else {
      button?.title = ""
      button?.setAccessibilityValue(nil)
    }
    guard text || animate else { return }
    sampling = Task.detached(priority: .utility) { [weak self] in
      var network = NetworkSpeedSampler()
      var sampler = PulseMenuSampler(metrics: selected, animateIcon: animate)
      let interval = enabled ? 1 : sampler.interval
      var tick = 0
      while !Task.isCancelled {
        let speed = enabled ? network.sample() : nil
        let sample = sampler.sample(at: tick)
        await self?.show(speed, sample: sample)
        tick += interval
        try? await Task.sleep(for: .seconds(interval), tolerance: .milliseconds(100))
      }
    }
  }

  private func show(_ speed: NetworkSpeed?, sample: PulseMenuSample?) {
    guard !Task.isCancelled else { return }
    if animating { onCPU?(sample?.cpu) }
    guard currentSpeed || !currentMetrics.isEmpty else { return }
    lastSpeed = speed
    lastSample = sample
    render()
  }

  private func render() {
    guard let button else { return }
    let title = Self.readings(
      lastSample, metrics: currentMetrics, speed: lastSpeed, withSpeed: currentSpeed,
      trailingIcon: button.imagePosition == .imageTrailing, colors: colors, layout: layout)
    guard !button.attributedTitle.isEqual(to: title) else { return }
    button.attributedTitle = title
    button.setAccessibilityValue(
      Self.spokenReadings(
        lastSample, metrics: currentMetrics, speed: lastSpeed, withSpeed: currentSpeed))
  }

  static func spokenReadings(
    _ sample: PulseMenuSample?, metrics: [PulseMetric], speed: NetworkSpeed?, withSpeed: Bool
  ) -> String {
    var values = [String]()
    if withSpeed {
      values.append("Download " + (speed?.downloadText ?? "unavailable"))
      values.append("Upload " + (speed?.uploadText ?? "unavailable"))
    }
    let readings = sample ?? PulseMenuSample()
    values.append(contentsOf: PulseMetric.selected(metrics).map { readings.title($0) })
    return values.joined(separator: ", ")
  }
}
