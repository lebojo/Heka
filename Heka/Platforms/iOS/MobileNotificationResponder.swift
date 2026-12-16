import Foundation
import Observation
import UserNotifications

@MainActor @Observable final class MobileNotificationResponder: NSObject, UNUserNotificationCenterDelegate {
    static let shared = MobileNotificationResponder()

    var openedTerminal: UUID?

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let terminal = AgentNotifications.terminalID(in: response.notification.request.content.userInfo) else { return }
        await MainActor.run { openedTerminal = terminal }
    }
}
