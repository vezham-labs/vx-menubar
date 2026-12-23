import AppKit

@MainActor
final class NetworkSpeedDisplay {
  private weak var button: NSStatusBarButton?
  private var sampling: Task<Void, Never>?
  private var currentMetric: PulseMetric = .none
  private var currentSpeed = false

  init(button: NSStatusBarButton) {
    self.button = button
  }

  deinit { sampling?.cancel() }

  func setEnabled(_ enabled: Bool, metric: PulseMetric = .none, icon: Bool = true) {
    let active = enabled || metric != .none
    button?.imagePosition = active ? (icon ? .imageLeading : .noImage) : .imageOnly
    guard currentSpeed != enabled || currentMetric != metric else { return }
    currentSpeed = enabled
    currentMetric = metric
    sampling?.cancel()
    if active {
      button?.cell?.usesSingleLineMode = false
      button?.cell?.wraps = true
      show(nil, sample: nil)
      sampling = Task.detached(priority: .utility) { [weak self] in
        var sampler = NetworkSpeedSampler()
        var metrics = PulseMenuSampler()
        while !Task.isCancelled {
          let speed = enabled ? sampler.sample() : nil
          let sample = metric == .none ? nil : metrics.sample()
          await self?.show(speed, sample: sample)
          try? await Task.sleep(for: .seconds(1), tolerance: .milliseconds(100))
        }
      }
    } else {
      sampling?.cancel()
      sampling = nil
      button?.title = ""
      button?.imagePosition = .imageOnly
      button?.setAccessibilityValue(nil)
    }
  }

  private func show(_ speed: NetworkSpeed?, sample: PulseMenuSample?) {
    guard !Task.isCancelled, let button else { return }
    let title = Self.readings(sample, metric: currentMetric, speed: speed, withSpeed: currentSpeed)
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
