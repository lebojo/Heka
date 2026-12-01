import Foundation
import UserNotifications

struct AppUpdateNotifier: AppUpdateNotifying {
    nonisolated static let urlKey = "url"

    func notify(_ release: AppUpdateRelease, currentVersion: String) async -> Bool {
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert])) == true else { return false }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Heka \(release.name) is available")
        content.body = String(localized: "You’re using version \(currentVersion). Open the release to download the update.")
        content.userInfo = [Self.urlKey: release.url.absoluteString]
        let identifier = "update-\(release.tag)"
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        let superseded = await center.deliveredNotifications().map(\.request.identifier)
            .filter { $0.hasPrefix("update-") && $0 != identifier }
        center.removeDeliveredNotifications(withIdentifiers: superseded)
        do {
            try await center.add(request)
            return true
        } catch {
            return false
        }
    }
}
