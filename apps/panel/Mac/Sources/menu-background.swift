import AppKit

final class MenuBackground: NSView {
  static let margin: CGFloat = 80
  private let shade = CALayer()

  override init(frame: CGRect) {
    super.init(frame: frame)
    wantsLayer = true
    shade.shadowColor = NSColor.black.cgColor
    shade.shadowOpacity = 0.06
    shade.shadowRadius = 14
    shade.shadowOffset = .zero
    layer?.addSublayer(shade)
  }

  required init?(coder: NSCoder) { nil }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func layout(around panel: CGRect, footer: CGSize) {
    guard !panel.isEmpty else { return }
    let tiles = panel.insetBy(dx: PanelView.inset, dy: PanelView.inset)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    shade.frame = bounds
    shade.shadowPath = Self.outline(tiles: tiles, footer: footer)
    CATransaction.commit()
  }

  private static func outline(tiles: CGRect, footer: CGSize) -> CGPath {
    let inset: CGFloat = 3
    let bottom = footer == .zero ? 0 : footer.height + PanelView.spacing
    let body = tiles.divided(atDistance: bottom, from: .minYEdge).remainder
    let path = CGMutablePath()
    path.addRoundedRect(
      in: body.insetBy(dx: inset, dy: inset), cornerWidth: 29 - inset, cornerHeight: 29 - inset)
    if bottom > 0 {
      // vx-bot/NOTE: Bridge the last gap only above the centered footer, leaving its sides clear.
      let tail = CGRect(
        x: tiles.midX - footer.width / 2, y: tiles.minY, width: footer.width,
        height: bottom + PanelView.spacing * 2)
      path.addRoundedRect(
        in: tail.insetBy(dx: inset, dy: inset), cornerWidth: 15 - inset, cornerHeight: 15 - inset)
    }
    return path
  }
}
