import Foundation
import SystemConfiguration

struct NetworkSpeed: Equatable, Sendable {
  let download: Double
  let upload: Double

  var downloadText: String { Self.format(download) }
  var uploadText: String { Self.format(upload) }

  private static func format(_ bytesPerSecond: Double) -> String {
    var value = bytesPerSecond
    var unit = "B/s"
    for next in ["KB/s", "MB/s", "GB/s", "TB/s"] {
      guard value >= 999.5 else { break }
      value /= 1_000
      unit = next
    }
    let digits = value < 9.95 && unit != "B/s" ? "%.1f" : "%.0f"
    return String(format: digits, value) + " " + unit
  }
}

struct NetworkSpeedSampler: Sendable {
  struct Counters: Sendable {
    let interface: UInt32
    let received: UInt64
    let sent: UInt64
  }

  private var previous: (counters: Counters, time: ContinuousClock.Instant)?

  mutating func sample() -> NetworkSpeed? {
    update(Self.readCounters(), at: .now)
  }

  mutating func update(_ current: Counters?, at time: ContinuousClock.Instant) -> NetworkSpeed? {
    defer { previous = current.map { ($0, time) } }
    guard let current, let previous, current.interface == previous.counters.interface,
      current.received >= previous.counters.received, current.sent >= previous.counters.sent
    else { return nil }
    // vx-bot/NOTE: ContinuousClock includes time asleep. Restart after a long gap.
    let elapsed = time - previous.time
    guard elapsed > .zero, elapsed <= .seconds(5) else { return nil }
    let parts = elapsed.components
    let seconds = Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    return NetworkSpeed(
      download: Double(current.received - previous.counters.received) / seconds,
      upload: Double(current.sent - previous.counters.sent) / seconds)
  }

  private static func readCounters() -> Counters? {
    // vx-bot/NOTE: Count a single primary route so VPN and physical traffic cannot overlap.
    let keys = [kSCEntNetIPv4, kSCEntNetIPv6].map {
      SCDynamicStoreKeyCreateNetworkGlobalEntity(nil, kSCDynamicStoreDomainState, $0) as String
    }
    guard
      let routes = SCDynamicStoreCopyMultiple(nil, keys as CFArray, nil) as? [String: [String: Any]]
    else { return nil }
    for key in keys {
      guard let name = routes[key]?[kSCDynamicStorePropNetPrimaryInterface as String] as? String,
        let counters = counters(for: if_nametoindex(name))
      else { continue }
      return counters
    }
    return nil
  }

  private static func counters(for index: UInt32) -> Counters? {
    guard index > 0, let route = Int32(exactly: index) else { return nil }
    // vx-bot/NOTE: The indexed route dump starts with the 64-bit counters. The
    // 32-bit counters in getifaddrs can wrap during a transfer.
    var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, AF_LINK, NET_RT_IFLIST2, route]
    let count = UInt32(mib.count)
    let minimum = MemoryLayout<if_msghdr2>.size
    var length = 0
    guard sysctl(&mib, count, nil, &length, nil, 0) == 0, length >= minimum else { return nil }
    var data = Data(count: length)
    let result = data.withUnsafeMutableBytes { bytes in
      sysctl(&mib, count, bytes.baseAddress, &length, nil, 0)
    }
    guard result == 0, length >= minimum else { return nil }
    let header = data.withUnsafeBytes { $0.loadUnaligned(as: if_msghdr2.self) }
    guard header.ifm_type == RTM_IFINFO2, header.ifm_index == index,
      (minimum...length).contains(Int(header.ifm_msglen)),
      header.ifm_flags & IFF_UP != 0, header.ifm_flags & IFF_RUNNING != 0,
      header.ifm_flags & IFF_LOOPBACK == 0
    else { return nil }
    return Counters(
      interface: index, received: header.ifm_data.ifi_ibytes, sent: header.ifm_data.ifi_obytes)
  }
}
