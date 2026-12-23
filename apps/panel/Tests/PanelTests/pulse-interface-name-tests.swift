import Testing

@testable import Panel

struct PulseInterfaceNameTests {
  @Test func aStablePrimaryRouteReusesItsNameUntilRevalidation() {
    var lookup = PulseInterfaceName()
    let start = ContinuousClock.now
    var requests = [String]()
    func resolve(_ device: String) -> String? {
      requests.append(device)
      return requests.count == 1 ? "Wi-Fi" : "Renamed interface"
    }
    let first = lookup.name(for: "en0", at: start, resolve: resolve)
    let cached = lookup.name(for: "en0", at: start + .seconds(59), resolve: resolve)
    #expect(first == "Wi-Fi" && cached == first)
    #expect(requests == ["en0"])
    let refreshed = lookup.name(for: "en0", at: start + .seconds(60), resolve: resolve)
    #expect(refreshed == "Renamed interface")
    #expect(requests == ["en0", "en0"])
  }

  @Test func changingRouteDisconnectingOrUsingATunnelInvalidatesTheOldName() {
    var lookup = PulseInterfaceName()
    var requests = [String]()
    let routes: [String?] = ["en0", "en1", "en0", nil, "en0", "utun2", "en0"]
    let labels = routes.map { route in
      lookup.name(for: route) { device in
        requests.append(device)
        return device == "en0" ? "Wi-Fi" : "Ethernet"
      }
    }
    #expect(labels == ["Wi-Fi", "Ethernet", "Wi-Fi", nil, "Wi-Fi", "Tunnel", "Wi-Fi"])
    #expect(requests == ["en0", "en1", "en0", "en0", "en0"])
  }

  @Test func unresolvedNamesAreRetriedOnTheNextFrame() {
    var lookup = PulseInterfaceName()
    let missing = lookup.name(for: "en8") { _ in nil }
    let next = lookup.name(for: "en8") { _ in "Ethernet" }
    #expect(missing == "en8")
    #expect(next == "Ethernet")
  }
}
