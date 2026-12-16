public enum Edge: String, Codable, CaseIterable, Sendable {
  case full = "Full right"
  case upper = "Upper half"
  case lower = "Lower half"
  case left = "Full left"
  case top = "Top"
  case bottom = "Bottom"

  public var isLeft: Bool { self == .left }
  public var isVertical: Bool { self == .top || self == .bottom }

  public var opposite: Edge {
    switch self {
    case .full, .upper, .lower: .left
    case .left: .full
    case .top: .bottom
    case .bottom: .top
    }
  }

  public func accepts(_ fraction: Double) -> Bool {
    guard (0...1).contains(fraction) else { return false }
    switch self {
    case .full, .left, .top, .bottom: return true
    case .upper: return fraction < 0.5
    case .lower: return fraction >= 0.5
    }
  }

  public func overlaps(_ edge: Edge) -> Bool {
    self == edge || (opposite == edge.opposite && (self == .full || edge == .full))
  }

  // vx-bot/NOTE: Each half of the controller maps to the full height of its receiver.
  public func remote(_ local: Double) -> Double {
    switch self {
    case .full, .left, .top, .bottom: min(1, max(0, local))
    case .upper: min(1, max(0, local * 2))
    case .lower: min(1, max(0, local * 2 - 1))
    }
  }

  public func home(_ remote: Double) -> Double {
    let fraction = min(1, max(0, remote))
    switch self {
    case .full, .left, .top, .bottom: return fraction
    case .upper: return fraction / 2
    case .lower: return 0.5 + fraction / 2
    }
  }
}
