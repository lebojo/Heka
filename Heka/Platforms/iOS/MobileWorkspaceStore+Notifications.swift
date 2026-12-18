import Foundation

extension MobileWorkspaceStore {
    private static let notificationsKey = "mobileAgentNotifications"

    static func savedNotifications() -> AgentNotificationSettings {
        UserDefaults.standard.data(forKey: notificationsKey)
            .flatMap { try? JSONDecoder().decode(AgentNotificationSettings.self, from: $0) } ?? AgentNotificationSettings()
    }

    func saveNotifications() {
        guard let data = try? JSONEncoder().encode(notifications) else { return }
        UserDefaults.standard.set(data, forKey: Self.notificationsKey)
    }

    func observeAttention() {
        guard notifications.notifies || !attention.isEmpty else { return }
        let events = attention.update(statuses: activity.statuses, focused: selection.map { [$0] } ?? [], settings: notifications, now: .now)
        notificationDelivery.deliver(events) { [workspace, activity] terminal, kind in
            guard let context = TerminalContext(terminalID: terminal, in: workspace.projects) else { return nil }
            return AgentNotificationContent(kind: kind, terminal: context.terminal.name, project: context.project.name,
                                            branch: activity.branches[context.worktree.path]?.name, environment: nil,
                                            request: activity.terminals[terminal]?.request)
        } failed: { [weak self] message in
            if self?.error == nil { self?.error = message }
        }
    }

    func openNotifiedSession(_ terminal: UUID) {
        guard workspace.projects.isEmpty || TerminalContext(terminalID: terminal, in: workspace.projects) != nil else {
            error = String(localized: "This session is no longer available: it was closed on the Mac or belongs to another environment.")
            return
        }
        selection = terminal
    }
}
