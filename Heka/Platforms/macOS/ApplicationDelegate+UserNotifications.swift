import AppKit
import UserNotifications

extension ApplicationDelegate: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let userInfo = response.notification.request.content.userInfo
        if let terminal = AgentNotifications.terminalID(in: userInfo) {
            await MainActor.run { showTerminal(terminal) }
            return
        }
        guard let link = userInfo[AppUpdateNotifier.urlKey] as? String,
              let url = URL(string: link) else { return }
        await MainActor.run { _ = NSWorkspace.shared.open(url) }
    }

    func showTerminal(_ id: UUID) {
        guard let store else {
            notifiedTerminal = id
            return
        }
        notifiedTerminal = nil
        NSApp.activate()
        if let window = NSApp.windows.first(where: { $0.isWorkspace && ($0.isVisible || $0.isMiniaturized) }) {
            window.makeKeyAndOrderFront(nil)
        } else {
            openWorkspace?()
        }
        guard let context = store.context(for: id) else {
            store.errorMessage = String(localized: "The terminal of this notification is no longer open.")
            return
        }
        if context.environmentID != store.activeEnvironmentID {
            environments?.store.activeEnvironmentID = context.environmentID
            store.switchEnvironment(to: context.environmentID)
        }
        store.selection = id
        store.revealSelectedTerminal()
    }
}
