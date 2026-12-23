import AppKit
import UserNotifications

extension PulseAlerts: UNUserNotificationCenterDelegate {
  private static let category = "panel.pulse.recording"
  private static let muteAction = "panel.pulse.mute"

  static func authorize(_ owner: PulseAlerts, prompt: Bool) async -> Bool {
    let center = UNUserNotificationCenter.current()
    let settings = await center.notificationSettings()
    if settings.authorizationStatus == .notDetermined && prompt {
      guard (try? await center.requestAuthorization(options: [.alert])) == true else {
        return false
      }
    } else if settings.authorizationStatus != .authorized {
      return false
    }
    guard !Task.isCancelled else { return false }
    center.delegate = owner
    let action = UNNotificationAction(
      identifier: muteAction, title: "Mute alerts for this app", options: [.authenticationRequired])
    center.setNotificationCategories([
      UNNotificationCategory(identifier: category, actions: [action], intentIdentifiers: [])
    ])
    return true
  }

  static func appName(_ id: String) -> String {
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
      return id
    }
    return url.deletingPathExtension().lastPathComponent
  }

  static func notify(_ notice: PulseNotice) async {
    let content = UNMutableNotificationContent()
    content.title = notice.both ? "Camera and microphone in use" : notice.kind.title
    if let id = notice.appID {
      let devices = notice.both ? "camera and microphone" : notice.kind.rawValue
      content.body = appName(id) + " started using your " + devices + "."
      content.categoryIdentifier = category
      content.userInfo = ["app": id]
    } else if let detail = notice.detail {
      content.body = detail
    } else {
      content.body = "macOS didn’t identify the app."
    }
    let request = UNNotificationRequest(
      identifier: UUID().uuidString, content: content, trigger: nil)
    try? await UNUserNotificationCenter.current().add(request)
  }

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification
  ) async -> UNNotificationPresentationOptions {
    [.banner, .list]
  }

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
  ) async {
    let content = response.notification.request.content
    let action = response.actionIdentifier
    let category = content.categoryIdentifier
    guard let id = content.userInfo["app"] as? String else { return }
    await MainActor.run {
      if action == Self.muteAction && category == Self.category { mute(id, muted: true) }
    }
  }
}
