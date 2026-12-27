import Foundation
import UserNotifications

/// Messages of macOS. Without a sound, because nothing here is urgent.
@MainActor
final class Messages: NSObject, UNUserNotificationCenterDelegate {
  nonisolated private static let program = "program"
  /// Called with the program of a message that somebody clicked.
  var open: (String?) -> Void = { _ in }

  func ask() async -> Bool {
    let center = UNUserNotificationCenter.current()
    center.delegate = self
    return (try? await center.requestAuthorization(options: [.alert])) ?? false
  }

  func send(title: String, text: String, program: String?) {
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = text
    if let program { content.userInfo = [Self.program: program] }
    let request = UNNotificationRequest(
      identifier: UUID().uuidString, content: content, trigger: nil)
    UNUserNotificationCenter.current().add(request)
  }

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
  ) async {
    let program = response.notification.request.content.userInfo[Self.program] as? String
    await MainActor.run { open(program) }
  }

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification
  ) async -> UNNotificationPresentationOptions { [.banner, .list] }
}
