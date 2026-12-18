import AppKit
import Observation

@MainActor final class AgentAttentionMonitor {
    private let store: WorkspaceStore
    private let settings: SettingsStore
    private let automations: AutomationStore
    private let notifications = AgentNotifications()
    private var attention = AgentAttention()
    private var backgroundWatch: Task<Void, Never>?
    private var windowChanges: [Task<Void, Never>] = []
    private var badge = 0
    private var waitingRuns: Set<UUID> = []
    private var isStopped = false

    init(store: WorkspaceStore, settings: SettingsStore, automations: AutomationStore) {
        self.store = store
        self.settings = settings
        self.automations = automations
        store.agentsObserved = { [weak self] in self?.evaluate() }
        observeSettings()
        let names: [Notification.Name] = [NSApplication.didBecomeActiveNotification, NSWindow.didBecomeKeyNotification,
                                          NSWindow.didResignKeyNotification, NSWindow.didMiniaturizeNotification,
                                          NSWindow.didDeminiaturizeNotification]
        windowChanges = names.map { name in
            Task { [weak self] in
                for await _ in NotificationCenter.default.notifications(named: name) { self?.evaluate() }
            }
        }
        evaluate()
    }

    func stop() {
        isStopped = true
        windowChanges.forEach { $0.cancel() }
        AgentNotifications.remove(attention.posted)
        attention = AgentAttention()
        setBadge(0)
        watchInBackground(false)
    }

    private var isIdle: Bool { attention.isEmpty && badge == 0 && backgroundWatch == nil }

    private func observeSettings() {
        guard !isStopped else { return }
        withObservationTracking { _ = (settings.notifications, store.selection, store.activeWindow.isVisible, automations.waitingTerminals) } onChange: { [weak self] in
            Task { @MainActor in
                self?.evaluate()
                self?.observeSettings()
            }
        }
    }

    private func evaluate() {
        guard !isStopped else { return }
        let options = settings.notifications
        let waiting = automations.waitingTerminals
        AgentNotifications.remove(Array(store.frontTerminals.intersection(waiting).union(waitingRuns.subtracting(waiting))))
        waitingRuns = waiting
        guard options.isActive || !isIdle else { return }
        let statuses = store.sessions.agentStatuses
        let events = attention.update(statuses: statuses, focused: options.notifies ? store.frontTerminals : [],
                                   announcedElsewhere: automations.runningTerminals, settings: options, now: .now)
        notifications.deliver(events) { [store] terminal, kind in
            Self.content(for: terminal, kind: kind, in: store)
        } failed: { [weak store] message in
            store?.errorMessage = message
        }
        setBadge(options.badge ? statuses.values.filter { $0 == .waitingForInput }.count : 0)
        watchInBackground(options.isActive && statuses.values.contains(.working))
    }

    private func setBadge(_ count: Int) {
        guard badge != count else { return }
        badge = count
        NSApp.dockTile.badgeLabel = count > 0 ? String(count) : nil
    }

    private func watchInBackground(_ isNeeded: Bool) {
        guard isNeeded != (backgroundWatch != nil) else { return }
        if isNeeded {
            backgroundWatch = Task { [sessions = store.sessions] in await sessions.watchAgents(inBackground: true) }
        } else {
            backgroundWatch?.cancel()
            backgroundWatch = nil
        }
    }

    private static func content(for terminal: UUID, kind: AgentAttention.Kind, in store: WorkspaceStore) -> AgentNotificationContent? {
        guard let context = store.context(for: terminal) else { return nil }
        let environment = context.workspaceID == store.activeEnvironmentID ? nil : store.environmentName(context.workspaceID)
        return AgentNotificationContent(kind: kind, terminal: context.terminal.name, project: context.project.name,
                                        branch: store.sessions.branch(for: terminal, initialPath: context.worktree.path)?.name,
                                        environment: environment,
                                        request: store.sessions.session(terminal)?.transcript.turn?.approvals.first?.title)
    }
}
