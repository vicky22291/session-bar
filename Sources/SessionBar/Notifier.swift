import Foundation
import SessionBarCore
import UserNotifications

/// macOS notifications for "a session needs you"; clicking one goes to the session's tab.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    var onOpen: ((String) -> Void)?
    private var isAllowed = false
    /// UNUserNotificationCenter only works inside an app bundle; `swift run` falls back to osascript.
    private var isBundled: Bool { Bundle.main.bundleIdentifier != nil && Bundle.main.bundlePath.hasSuffix(".app") }

    func setUp() {
        guard isBundled else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { ok, _ in
            self.isAllowed = ok
        }
    }

    func post(id: String, title: String, body: String) {
        guard isBundled, isAllowed else {
            let esc = { (s: String) in s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }
            DispatchQueue.global().async {
                _ = Shell.run(["/usr/bin/osascript", "-e", "display notification \"\(esc(body))\" with title \"\(esc(title))\""])
            }
            return
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["id": id]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "\(id)-\(Date().timeIntervalSince1970)",
                                                                     content: content, trigger: nil))
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if let id = response.notification.request.content.userInfo["id"] as? String {
            DispatchQueue.main.async { self.onOpen?(id) }
        }
        completionHandler()
    }
}

