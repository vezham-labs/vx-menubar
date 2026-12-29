import Foundation
import Network
import dnssd

@MainActor
public final class LinkDiscovery {
  public static let serviceType = "_vx-panel._tcp"
  public enum State: Equatable, Sendable {
    case ready([String])
    case waiting
    case failed
    case policyDenied

    init?(_ state: NWBrowser.State, services: [String]) {
      switch state {
      case .ready:
        self = .ready(Set(services.filter { $0.hasPrefix("pair-") }).sorted())
      case .waiting(let error), .failed(let error):
        if case .dns(let code) = error, code == kDNSServiceErr_PolicyDenied {
          self = .policyDenied
        } else if case .waiting = state {
          self = .waiting
        } else {
          self = .failed
        }
      default: return nil
      }
    }

    public var invitations: [String] {
      guard case .ready(let names) = self else { return [] }
      return names
    }
  }

  public var changed: (State) -> Void = { _ in }
  private var browser: NWBrowser?

  public init() {}

  // vx-bot/NOTE: Trusted listeners use opaque per-pair names and never appear as invitations.
  public static func invitation(_ host: String) -> String {
    var title = ""
    for character in host where !character.isNewline {
      guard title.utf8.count + character.utf8.count <= 58 else { break }
      title.append(character)
    }
    return "pair-" + (title.isEmpty ? "Mac" : title)
  }

  public static func service(for id: UUID) -> String { "link-" + id.uuidString }

  public func start() {
    guard browser == nil else { return }
    let browser = NWBrowser(for: .bonjour(type: Self.serviceType, domain: "local."), using: .tcp)
    self.browser = browser
    browser.stateUpdateHandler = { [weak self, weak browser] state in
      MainActor.assumeIsolated {
        guard let self, let browser, self.browser === browser else { return }
        if case .failed = state { self.stop() }
        self.publish(state, results: browser.browseResults)
      }
    }
    browser.browseResultsChangedHandler = { [weak self, weak browser] results, _ in
      MainActor.assumeIsolated {
        guard let self, let browser, self.browser === browser else { return }
        // vx-bot/NOTE: An empty result can arrive after a policy denial. Only a ready browser clears it.
        self.publish(browser.state, results: results)
      }
    }
    browser.start(queue: .main)
  }

  private func publish(_ state: NWBrowser.State, results: Set<NWBrowser.Result>) {
    let names = results.compactMap { result -> String? in
      guard case .service(let name, _, _, _) = result.endpoint else { return nil }
      return name
    }
    if let snapshot = State(state, services: names) { changed(snapshot) }
  }

  public func stop() {
    browser?.cancel()
    browser = nil
  }
}
