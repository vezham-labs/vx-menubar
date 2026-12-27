import Network

public enum LinkTransport: Equatable, Sendable {
  case directWiFi, localNetwork, unknown

  init(interface: String?) {
    guard let interface, !interface.isEmpty else {
      self = .unknown
      return
    }
    // vx-bot/NOTE: A peer-capable path may still carry traffic over the LAN.
    // Use the scoped interface macOS actually supplied, never a fixed device index.
    self = interface.hasPrefix("awdl") ? .directWiFi : .localNetwork
  }
}

@MainActor
final class DirectWiFiSearch {
  private var browser: NWBrowser?
  private var deadline: Task<Void, Never>?
  private var completion: ((NWInterface?) -> Void)?

  func start(service: String, completion: @escaping (NWInterface?) -> Void) {
    stop()
    self.completion = completion
    let parameters = NWParameters.tcp
    parameters.includePeerToPeer = true
    let browser = NWBrowser(
      for: .bonjour(type: LinkDiscovery.serviceType, domain: "local."), using: parameters)
    self.browser = browser
    browser.browseResultsChangedHandler = { [weak self, weak browser] results, _ in
      MainActor.assumeIsolated {
        guard let self, let browser, self.browser === browser else { return }
        for result in results {
          guard case .service(let name, _, _, _) = result.endpoint, name == service,
            let direct = result.interfaces.first(where: {
              LinkTransport(interface: $0.name) == .directWiFi
            })
          else { continue }
          self.finish(direct)
          return
        }
      }
    }
    browser.stateUpdateHandler = { [weak self, weak browser] state in
      MainActor.assumeIsolated {
        guard let self, let browser, self.browser === browser else { return }
        if case .failed = state { self.finish(nil) }
      }
    }
    deadline = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(3)) } catch { return }
      self?.finish(nil)
    }
    browser.start(queue: .main)
  }

  private func finish(_ interface: NWInterface?) {
    guard let resolve = completion else { return }
    // vx-bot/NOTE: Cancelling discovery here can tear down the direct path
    // before Network finishes connecting. Deliver the result only once and
    // keep the browser until the authenticated connection is ready or stops.
    completion = nil
    deadline?.cancel()
    deadline = nil
    if interface == nil { stop() }
    resolve(interface)
  }

  func stop() {
    deadline?.cancel()
    deadline = nil
    browser?.cancel()
    browser = nil
    completion = nil
  }
}
