import Foundation
import Network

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

  func url(for mac: HeadlessMac) -> URL? {
    guard let url = mac.sharingURL else { return nil }
    // vx-bot/NOTE: Apple associates saved logins with the hostname. Override it
    // only when Screen Sharing would otherwise select an unresponsive IPv4 address.
    if case .ipv4 = self { return url }
    guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
    parts.host = "[\(address)]"
    return parts.url
  }
}

enum SharingService {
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
