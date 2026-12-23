import AppKit

@MainActor
final class NetworkSpeedDisplay {
  private weak var button: NSStatusBarButton?
  private var sampling: Task<Void, Never>?
  var onCPU: ((Double?) -> Void)?
  private var currentMetrics: [PulseMetric] = []
  private var animating = false
  private var currentSpeed = false

  init(button: NSStatusBarButton) {
    self.button = button
  }

  deinit { sampling?.cancel() }

  func setEnabled(
    _ enabled: Bool, metrics: [PulseMetric] = [], icon: Bool = true, animateIcon: Bool = false
  ) {
    let selected = PulseMetric.selected(metrics)
    let text = enabled || !selected.isEmpty
    let animate = animateIcon && (icon || !text)
    button?.imagePosition = text ? (icon ? .imageLeading : .noImage) : .imageOnly
    guard currentSpeed != enabled || currentMetrics != selected || animating != animate else {
      return
    }
    currentSpeed = enabled
    currentMetrics = selected
    animating = animate
    sampling?.cancel()
    sampling = nil
    if !animate { onCPU?(nil) }
    if text {
      button?.cell?.usesSingleLineMode = false
      button?.cell?.wraps = true
      show(nil, sample: nil)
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
    guard !Task.isCancelled, let button else { return }
    if animating { onCPU?(sample?.cpu) }
    guard currentSpeed || !currentMetrics.isEmpty else { return }
    let title = Self.readings(
      sample, metrics: currentMetrics, speed: speed, withSpeed: currentSpeed)
    guard button.title != title.string else { return }
    button.attributedTitle = title
    button.setAccessibilityValue(title.string.replacingOccurrences(of: "\n", with: ", "))
  }

  static func title(for speed: NetworkSpeed?) -> NSAttributedString {
    let down = speed?.downloadText ?? "—"
    let up = speed?.uploadText ?? "—"
    let text = "↓\t\(down)\n↑\t\(up)"
    // vx-bot/NOTE: Both lines end at the same tab stop so changing units
    // never moves Panel or the other items in the menu bar.
    let style = NSMutableParagraphStyle()
    style.tabStops = [NSTextTab(textAlignment: .right, location: 57)]
    style.minimumLineHeight = 10
    style.maximumLineHeight = 10
    return NSAttributedString(
      string: text,
      attributes: [
        .font: NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .medium),
        .paragraphStyle: style, .baselineOffset: -4.25,
      ])
  }
}
