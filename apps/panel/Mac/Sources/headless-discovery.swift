import Foundation
import dnssd

// vx-bot/NOTE: FileVault can advertise a different IPv6 address while the last
// desktop address still resolves. Track only the explicitly configured Mac.
@MainActor
final class HeadlessDiscovery {
  private var service: DNSServiceRef?
  private let changed: @MainActor () -> Void

  init?(host: String, changed: @escaping @MainActor () -> Void) {
    self.changed = changed
    guard HeadlessMac.validHost(host) else { return nil }
    let result = DNSServiceGetAddrInfo(
      &service, 0, 0, 0, host + ".",
      { _, flags, _, error, _, _, _, pointer in
        guard error == kDNSServiceErr_NoError, flags & UInt32(kDNSServiceFlagsAdd) != 0,
          let pointer
        else { return }
        let watcher = Unmanaged<HeadlessDiscovery>.fromOpaque(pointer).takeUnretainedValue()
        MainActor.assumeIsolated { watcher.changed() }
      }, Unmanaged.passUnretained(self).toOpaque())
    guard result == kDNSServiceErr_NoError, let service,
      DNSServiceSetDispatchQueue(service, .main) == kDNSServiceErr_NoError
    else { return nil }
  }

  isolated deinit {
    if let service { DNSServiceRefDeallocate(service) }
  }
}
