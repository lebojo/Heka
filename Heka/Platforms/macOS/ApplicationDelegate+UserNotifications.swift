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
        guard let context = store.context(for: id) else {
            store.errorMessage = String(localized: "The terminal of this notification is no longer open.")
            return
        }
        if store.windows.isEmpty {
            environments?.store.activeEnvironmentID = context.workspaceID
            openWorkspace?()
        }
        store.activeWindow.focusWindow?()
        do { try store.reveal(.terminal(id)) }
        catch { store.errorMessage = error.localizedDescription }
    }
}
