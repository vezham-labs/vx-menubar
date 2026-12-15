import CoreGraphics
import DisplayKit
import Foundation

// vx-bot/REF: MonitorControl OSDUtils.swift and Bridging-Header.h (MIT). macOS provides
// this private, one-way helper for system indicators. Keep it optional.
@objc(OSDUIHelperProtocol) private protocol IndicatorService {
  @objc(showImage:onDisplayID:priority:msecUntilFade:filledChiclets:totalChiclets:locked:)
  func showImage(
    _ image: Int64, onDisplayID display: UInt32, priority: UInt32, msecUntilFade: UInt32,
    filledChiclets: UInt32, totalChiclets: UInt32, locked: Bool)

  @objc(showImage:onDisplayID:priority:msecUntilFade:)
  func showImage(
    _ image: Int64, onDisplayID display: UInt32, priority: UInt32, msecUntilFade: UInt32)
}

@MainActor
final class SystemIndicator {
  private var connection: NSXPCConnection?
  private var generation = 0
  private var retryAfter = ContinuousClock.now
  private var pending: (@MainActor @Sendable () -> Void)?
  private var expiry: Task<Void, Never>?

  func show(
    _ control: Control, value: Double, display: CGDirectDisplayID,
    fallback: @escaping @MainActor @Sendable () -> Void
  ) {
    guard value.isFinite, display != kCGNullDirectDisplay, ContinuousClock.now >= retryAfter else {
      fallback()
      return
    }
    expiry?.cancel()
    pending = fallback
    // vx-bot/NOTE: A late interruption must not resurrect an expired HUD.
    expiry = Task { [weak self] in
      try? await Task.sleep(for: .seconds(1))
      if !Task.isCancelled { self?.pending = nil }
    }
    guard let service = proxy() else {
      reset(generation)
      return
    }
    let bounded = min(1, max(0, value))
    let icon: Int64
    switch control {
    case .brightness: icon = 1
    case .contrast: icon = 0
    case .volume: icon = bounded > 0 ? 3 : 4
    case .mute:
      service.showImage(
        bounded >= 0.5 ? 4 : 3, onDisplayID: display, priority: 500, msecUntilFade: 1000)
      return
    }
    service.showImage(
      icon, onDisplayID: display, priority: 500, msecUntilFade: 1000,
      filledChiclets: UInt32((100 * bounded).rounded()), totalChiclets: 100, locked: false)
  }

  private func proxy() -> IndicatorService? {
    let failure: @Sendable () -> Void = { [weak self, generation] in
      Task { @MainActor in self?.reset(generation) }
    }
    if connection == nil {
      let service = NSXPCConnection(machServiceName: "com.apple.OSDUIHelper", options: [])
      service.remoteObjectInterface = NSXPCInterface(with: IndicatorService.self)
      service.interruptionHandler = failure
      service.invalidationHandler = failure
      connection = service
      service.activate()
    }
    return connection?.remoteObjectProxyWithErrorHandler { @Sendable _ in failure() }
      as? IndicatorService
  }

  private func reset(_ id: Int) {
    // vx-bot/NOTE: XPC may report one failure through both proxy and connection callbacks.
    guard id == generation else { return }
    generation &+= 1
    connection?.invalidate()
    connection = nil
    retryAfter = .now.advanced(by: .seconds(3))
    expiry?.cancel()
    let fallback = pending
    pending = nil
    fallback?()
  }

  isolated deinit {
    expiry?.cancel()
    connection?.invalidate()
  }
}
