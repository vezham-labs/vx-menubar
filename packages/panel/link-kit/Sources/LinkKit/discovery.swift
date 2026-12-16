import Foundation
import Network

@MainActor
public final class LinkDiscovery {
  public static let serviceType = "_vx-panel._tcp"
  public var changed: ([String], String?) -> Void = { _, _ in }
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
        switch state {
        case .failed:
          self.stop()
          self.changed([], "Discovery failed. Check Local Network access.")
        case .waiting: self.changed([], "Waiting for Local Network access.")
        case .ready: self.changed([], nil)
        default: break
        }
      }
    }
    browser.browseResultsChangedHandler = { [weak self, weak browser] results, _ in
      MainActor.assumeIsolated {
        guard let self, let browser, self.browser === browser else { return }
        let names = results.compactMap { result -> String? in
          guard case .service(let name, _, _, _) = result.endpoint, name.hasPrefix("pair-")
          else { return nil }
          return name
        }
        self.changed(Set(names).sorted(), nil)
      }
    }
    browser.start(queue: .main)
  }

  public func stop() {
    browser?.cancel()
    browser = nil
  }
}
