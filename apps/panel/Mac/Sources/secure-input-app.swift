import AppKit
import Foundation
import LinkKit

enum SecureInputApp {
  // vx-bot/NOTE: This session field is advisory. It may be absent, stale or attributed
  // to a foreground app. Only IsSecureEventInputEnabled controls keyboard protection.
  @MainActor static func reportedName() -> String? {
    guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
      let pid = session["kCGSSessionSecureInputPID"] as? pid_t, pid > 0,
      let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
      app.bundleURL?.pathExtension == "app", app.bundleIdentifier != "com.apple.loginwindow"
    else { return nil }
    return validated(app.localizedName)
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
