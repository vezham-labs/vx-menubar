import Foundation
import Network

enum ScreenSharingMode: String, CaseIterable, Codable, Sendable {
  case standard
  case highPerformance
  case askEveryTime

  var title: String {
    switch self {
    case .standard: "Standard"
    case .highPerformance: "High Performance"
    case .askEveryTime: "Ask Every Time"
    }
  }

  // vx-bot/NOTE: These are Screen Sharing's session URL options. Leave the URL
  // unqualified for Apple's chooser. macOS can ignore undocumented options.
  var queryItems: [URLQueryItem]? {
    guard self != .askEveryTime else { return nil }
    return [
      URLQueryItem(name: "quality", value: self == .standard ? "adaptive" : "high"),
      URLQueryItem(name: "numVirtualDisplays", value: self == .standard ? "0" : "1"),
    ]
  }
}

enum SharingRoute: Sendable, Equatable {
  case ipv4(IPv4Address)
  case ipv6(IPv6Address)

  var address: String {
    switch self {
    case .ipv4(let ip): String(describing: ip).split(separator: "%")[0].description
    case .ipv6(let ip):
      ip.isLinkLocal
        ? String(describing: ip) : String(describing: ip).split(separator: "%")[0].description
    }
  }

  func sharingHost(for mac: HeadlessMac) -> String {
    if case .ipv4 = self { return mac.host }
    return address
  }

  func url(for mac: HeadlessMac) -> URL? {
    guard let url = mac.sharingURL else { return nil }
    if case .ipv4 = self { return url }
    guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
    parts.host = "[\(address)]"
    return parts.url
  }
}

enum SharingService {
  // vx-bot/NOTE: Screen Sharing saves a separate login per destination. A previous
  // host is only a preference among fresh RFB responses, never a connection target.
  static func ordered(_ available: [SharingRoute], for mac: HeadlessMac) -> [SharingRoute] {
    guard let previous = mac.lastSharingHost,
      let index = available.firstIndex(where: { $0.sharingHost(for: mac) == previous }),
      index != available.startIndex
    else { return available }
    var routes = available
    routes.insert(routes.remove(at: index), at: 0)
    return routes
  }

  static func routes(_ host: String) async -> [SharingRoute] {
    async let v4 = greeting(host, version: .v4)
    async let v6 = greeting(host, version: .v6)
    return await [v4, v6].compactMap { $0 }
  }

  private static func greeting(_ host: String, version: NWProtocolIP.Options.Version) async
    -> SharingRoute?
  {
    let parameters = NWParameters.tcp
    (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = version
    let connection = NWConnection(host: .init(host), port: 5900, using: parameters)
    return await withTaskCancellationHandler {
      await withCheckedContinuation { answer in
        // vx-bot/NOTE: The socket can open before the login window is ready.
        connection.receive(minimumIncompleteLength: 4, maximumLength: 12) { data, _, _, _ in
          defer { connection.cancel() }
          guard data?.starts(with: "RFB ".utf8) == true,
            case .hostPort(let remote, _)? = connection.currentPath?.remoteEndpoint
          else { return answer.resume(returning: nil) }
          switch remote {
          case .ipv4(let address): answer.resume(returning: .ipv4(address))
          case .ipv6(let address) where !address.isLinkLocal || address.interface != nil:
            answer.resume(returning: .ipv6(address))
          default: answer.resume(returning: nil)
          }
        }
        connection.start(queue: .global(qos: .utility))
        DispatchQueue.global().asyncAfter(deadline: .now() + 4) { connection.cancel() }
      }
    } onCancel: {
      connection.cancel()
    }
  }
}
