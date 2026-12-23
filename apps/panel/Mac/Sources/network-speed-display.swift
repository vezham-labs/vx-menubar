import AppKit

@MainActor
final class NetworkSpeedDisplay {
  private weak var button: NSStatusBarButton?
  private var sampling: Task<Void, Never>?

  init(button: NSStatusBarButton) {
    self.button = button
  }

  deinit { sampling?.cancel() }

  func setEnabled(_ enabled: Bool) {
    guard enabled != (sampling != nil) else { return }
    if enabled {
      button?.imagePosition = .imageLeading
      button?.cell?.usesSingleLineMode = false
      button?.cell?.wraps = true
      show(nil)
      sampling = Task.detached(priority: .utility) { [weak self] in
        var sampler = NetworkSpeedSampler()
        while !Task.isCancelled {
          let speed = sampler.sample()
          await self?.show(speed)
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

  private func show(_ speed: NetworkSpeed?) {
    guard !Task.isCancelled, let button else { return }
    let title = Self.title(for: speed)
    guard button.title != title.string else { return }
    button.attributedTitle = title
    button.setAccessibilityValue(
      speed.map { "Download \($0.downloadText), upload \($0.uploadText)" }
        ?? "Network speed unavailable")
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
