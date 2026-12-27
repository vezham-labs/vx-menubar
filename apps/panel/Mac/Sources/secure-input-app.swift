import AppKit
import Foundation
import LinkKit

enum SecureInputApp {
  struct Report {
    let pid: pid_t
    let name: String
    let foreground: Bool
  }

  struct Attribution {
    private var foregroundPID: pid_t?
    private(set) var ambiguous = false

    mutating func name(for report: Report?) -> String? {
      guard !ambiguous, let report else { return nil }
      // vx-bot/NOTE: A PID that follows focus during one uninterrupted lock
      // could disclose unrelated apps. Missing samples do not end that lock.
      if report.foreground {
        if let foregroundPID, foregroundPID != report.pid {
          ambiguous = true
          return nil
        }
        foregroundPID = report.pid
      }
      return report.name
    }
  }

  // vx-bot/NOTE: This session field is advisory. It may be absent, stale or attributed
  // to a foreground app. Only IsSecureEventInputEnabled controls keyboard protection.
  @MainActor static func reportedApp() -> Report? {
    guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
      let pid = session["kCGSSessionSecureInputPID"] as? pid_t, pid > 0,
      let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
      app.bundleURL?.pathExtension == "app", app.bundleIdentifier != "com.apple.loginwindow",
      let name = validated(app.localizedName)
    else { return nil }
    return Report(pid: pid, name: name, foreground: app.isActive)
  }

  static func validated(_ value: String?) -> String? {
    guard let value, value.utf8.count <= 192, value.count <= 64,
      !value.isEmpty, value == value.trimmingCharacters(in: .whitespacesAndNewlines),
      value.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil,
      !value.contains("/")
    else { return nil }
    return value
  }

  static func access(
    accepts: Bool, requests: Bool, peerAccepts: Bool, peerRequests: Bool,
    secure: Bool, sharing: Bool, appName: String?
  ) -> Message {
    let sending = requests && peerAccepts
    let paused = secure && (accepts || sending)
    let share = paused && sharing && (sending || (accepts && peerRequests))
    return .inputAllowed(
      accepts, pause: paused ? .secureInput : nil, wantsInput: requests ? true : nil,
      appName: share ? validated(appName) : nil)
  }
}
