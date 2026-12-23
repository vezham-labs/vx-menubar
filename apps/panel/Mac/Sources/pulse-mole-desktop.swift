import Darwin
import Foundation

struct PulseMoleDesktop: Sendable, Equatable {
  struct Health: Sendable, Equatable {
    struct Factor: Decodable, Sendable, Equatable {
      let label: String
      let penalty: Int
    }

    let score: Int
    let savedAt: Date
    let factors: [Factor]

    // vx-bot/NOTE: The desktop snapshot contains the number and penalties.
    // Describe that number using the same bands as the CLI.
    var label: String {
      switch score {
      case 85...: "Excellent"
      case 65...: "Good"
      case 45...: "Fair"
      default: "Needs Attention"
      }
    }

    var explanation: String {
      let time = savedAt.formatted(date: .omitted, time: .standard)
      let reasons = factors.map { "\($0.label) −\($0.penalty)" }
      return (["Mole Desktop · \(time)"] + reasons).joined(separator: " · ")
    }

    func isRecent(at now: Date) -> Bool {
      (0...75).contains(now.timeIntervalSince(savedAt))
    }
  }

  struct Totals: Sendable, Equatable {
    let cleaned: UInt64
    let apps: UInt64
    let optimizations: UInt64

    private static let bytesKey = "operationsLog.stats.bytesCleaned"
    private static let appsKey = "operationsLog.stats.appsUninstalled"
    private static let optimizationsKey = "operationsLog.stats.optimizationsRun"

    static func read() -> Self? {
      let keys = [bytesKey, appsKey, optimizationsKey]
      guard
        let counters = CFPreferencesCopyMultiple(
          keys as CFArray, domain as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost
        ) as? [String: NSNumber]
      else { return nil }
      return Self(counters: counters)
    }

    init?(counters: [String: NSNumber]) {
      func number(_ key: String) -> UInt64? {
        guard let value = counters[key], CFGetTypeID(value) != CFBooleanGetTypeID(),
          let integer = UInt64(value.stringValue), integer <= Int64.max
        else { return nil }
        return integer
      }
      guard let cleaned = number(Self.bytesKey), let apps = number(Self.appsKey),
        let optimizations = number(Self.optimizationsKey)
      else { return nil }
      self.cleaned = cleaned
      self.apps = apps
      self.optimizations = optimizations
    }

    var amount: String {
      if cleaned >= 1_000_000_000 {
        let gb = Double(cleaned) / 1_000_000_000
        return gb.formatted(.number.precision(.fractionLength(0))) + " GB"
      }
      return ByteCountFormatter.string(fromByteCount: Int64(cleaned), countStyle: .decimal)
    }
  }

  private struct Cache: Decodable {
    struct Score: Decodable {
      let healthScore: Int
      let healthFactors: [Health.Factor]?
    }
    let savedAt: Date
    let snapshot: Score
  }

  static let domain = "com.tw93.MoleApp"
  private static let byteLimit = 64 * 1024
  var health: Health?
  var totals: Totals?

  @concurrent static func read() async -> Self {
    let url = URL.cachesDirectory.appending(path: domain).appending(path: "status-snapshot.json")
    return Self(health: readHealth(url: url), totals: Totals.read())
  }

  // vx-bot/NOTE: The optional cache also includes network details. Keep
  // only the health fields, reject links and bound the read before decoding.
  static func readHealth(url: URL, now: Date = .now) -> Health? {
    let descriptor = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
    guard descriptor >= 0 else { return nil }
    let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    defer { try? file.close() }
    var info = stat()
    guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
      info.st_uid == getuid(), (1...Int64(byteLimit)).contains(info.st_size),
      let data = try? file.read(upToCount: byteLimit + 1), data.count == info.st_size,
      let record = try? JSONDecoder().decode(Cache.self, from: data),
      (0...100).contains(record.snapshot.healthScore)
    else { return nil }
    let factors = record.snapshot.healthFactors ?? []
    guard factors.count <= 16,
      factors.allSatisfy({
        (1...100).contains($0.penalty) && (1...120).contains($0.label.count)
          && $0.label.rangeOfCharacter(from: .controlCharacters) == nil
      })
    else { return nil }
    let result = Health(
      score: record.snapshot.healthScore, savedAt: record.savedAt, factors: factors)
    return result.isRecent(at: now) ? result : nil
  }
}
