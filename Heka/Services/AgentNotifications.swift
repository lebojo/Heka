import Foundation
import UserNotifications

@MainActor final class AgentNotifications {
    enum Permission: Equatable, Sendable {
        case allowed, denied, undetermined
    }

    nonisolated static let terminalKey = "terminal"
    nonisolated static let identifierPrefix = "agent-"

    private var pending: Task<Void, Never>?
    private var hasReportedFailure = false

    nonisolated static func identifier(for terminal: UUID) -> String { identifierPrefix + terminal.uuidString }

    nonisolated static func terminalID(in userInfo: [AnyHashable: Any]) -> UUID? {
        (userInfo[terminalKey] as? String).flatMap(UUID.init(uuidString:))
    }

    static func permission() async -> Permission {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .notDetermined: .undetermined
        case .denied: .denied
        default: .allowed
        }
    }

    static func requestPermission() async throws -> Permission {
        let current = await permission()
        guard current == .undetermined else { return current }
        return try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) ? .allowed : .denied
    }

    static func remove(_ terminals: [UUID]) {
        guard !terminals.isEmpty else { return }
        let identifiers = terminals.map(identifier(for:))
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    func deliver(_ events: [AgentAttention.Event], content: (UUID, AgentAttention.Kind) -> AgentNotificationContent?,
                 failed: @escaping @MainActor (String) -> Void) {
        var cleared: [UUID] = []
        var posts: [(terminal: UUID, content: AgentNotificationContent)] = []
        for event in events {
            switch event {
            case .clear(let terminal): cleared.append(terminal)
            case .notify(let terminal, let kind):
                if let content = content(terminal, kind) { posts.append((terminal, content)) }
            }
        }
        guard !cleared.isEmpty || !posts.isEmpty else { return }
        let previous = pending
        pending = Task { [weak self] in
            await previous?.value
            Self.remove(cleared)
            for post in posts {
                do {
                    if try await Self.post(post.content, identifier: Self.identifier(for: post.terminal), terminal: post.terminal) { self?.hasReportedFailure = false }
                } catch {
                    guard let self, !self.hasReportedFailure else { continue }
                    self.hasReportedFailure = true
                    failed(String(localized: "Heka couldn’t post a notification: \(error.localizedDescription) Check that notifications are allowed for Heka in the system settings."))
                }
            }
        }
    }

    static func post(_ content: AgentNotificationContent, identifier: String, terminal: UUID?) async throws -> Bool {
        guard try await requestPermission() == .allowed else { return false }
        let notification = UNMutableNotificationContent()
        notification.title = content.title
        notification.subtitle = content.subtitle
        notification.body = content.body
        notification.sound = .default
        if let terminal { notification.userInfo = [terminalKey: terminal.uuidString] }
        try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: identifier, content: notification, trigger: nil))
        return true
    }
}
