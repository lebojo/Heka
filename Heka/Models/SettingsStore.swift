import Foundation
import Observation

@MainActor @Observable final class SettingsStore {
    private enum Key {
        static let terminal = "settings.terminal"
        static let agentLaunch = "settings.agentLaunch"
        static let confirmations = "settings.confirmations"
        static let prompts = "settings.prompts"
        static let keepAwake = "settings.keepAwake"
        static let notifications = "settings.notifications"
        static let tasks = "settings.tasks"
        static let customAgents = "settings.customAgents"
        static let scrollback = "settings.scrollback"
        static let automationRunLimit = "settings.automationRunLimit"
        static let languageServers = "settings.languageServers"
    }

    var terminal: TerminalAppearance {
        didSet { if oldValue != terminal { save(terminal, forKey: Key.terminal) } }
    }
    var agentLaunch: AgentLaunch {
        didSet { if oldValue != agentLaunch { save(agentLaunch, forKey: Key.agentLaunch) } }
    }
    var confirmations: RemovalConfirmations {
        didSet { if oldValue != confirmations { save(confirmations, forKey: Key.confirmations) } }
    }
    var prompts: AgentPrompts {
        didSet { if oldValue != prompts { save(prompts, forKey: Key.prompts) } }
    }
    var keepAwake: KeepAwakePolicy {
        didSet { if oldValue != keepAwake { save(keepAwake, forKey: Key.keepAwake) } }
    }
    var notifications: AgentNotificationSettings {
        didSet { if oldValue != notifications { save(notifications, forKey: Key.notifications) } }
    }
    var tasks: TaskSettings {
        didSet { if oldValue != tasks { save(tasks, forKey: Key.tasks) } }
    }
    var customAgents: [AgentDefinition] {
        didSet { if oldValue != customAgents { save(customAgents, forKey: Key.customAgents) } }
    }
    var scrollback: ScrollbackRestoration {
        didSet { if oldValue != scrollback { save(scrollback, forKey: Key.scrollback) } }
    }
    var automationRunLimit: AutomationRunLimit {
        didSet { if oldValue != automationRunLimit { save(automationRunLimit, forKey: Key.automationRunLimit) } }
    }
    var languageServers: LanguageServerPermissions {
        didSet { if oldValue != languageServers { save(languageServers, forKey: Key.languageServers) } }
    }
    var worktreesDirectory: URL {
        didSet { if oldValue != worktreesDirectory { saveWorktreesDirectory() } }
    }
    var scannedWorktreesDirectories: [URL] {
        didSet { if oldValue != scannedWorktreesDirectories { saveScannedWorktreesDirectories() } }
    }
    var usesDefaultWorktreesDirectory: Bool { worktreesDirectory.path == WorkspaceDisk.defaultWorktreesDirectory.path }
    var creationWorktreesDirectory: URL { WorkspaceDisk.testWorktreesDirectory ?? worktreesDirectory }
    func watchedWorktreesDirectories(environments: [UUID]) -> [URL] {
        if let test = WorkspaceDisk.testWorktreesDirectory { return [test] }
        let all = [worktreesDirectory] + scannedWorktreesDirectories + EnvironmentDisk.worktreeFolders(for: environments)
        return all.enumerated().filter { index, url in !all.prefix(index).contains { $0.path == url.path } }.map(\.element)
    }
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        terminal = Self.load(TerminalAppearance.self, forKey: Key.terminal, from: defaults) ?? TerminalAppearance()
        agentLaunch = Self.load(AgentLaunch.self, forKey: Key.agentLaunch, from: defaults) ?? AgentLaunch()
        confirmations = Self.load(RemovalConfirmations.self, forKey: Key.confirmations, from: defaults) ?? RemovalConfirmations()
        prompts = Self.load(AgentPrompts.self, forKey: Key.prompts, from: defaults) ?? AgentPrompts()
        keepAwake = Self.load(KeepAwakePolicy.self, forKey: Key.keepAwake, from: defaults) ?? .standard
        notifications = Self.load(AgentNotificationSettings.self, forKey: Key.notifications, from: defaults) ?? AgentNotificationSettings()
        tasks = Self.load(TaskSettings.self, forKey: Key.tasks, from: defaults) ?? TaskSettings()
        customAgents = (Self.load([AgentDefinition].self, forKey: Key.customAgents, from: defaults) ?? []).filter(\.isUsableCustomAgent)
        scrollback = Self.load(ScrollbackRestoration.self, forKey: Key.scrollback, from: defaults) ?? ScrollbackRestoration()
        var storedLimit = Self.load(AutomationRunLimit.self, forKey: Key.automationRunLimit, from: defaults) ?? AutomationRunLimit()
        storedLimit.maximum = storedLimit.slots
        automationRunLimit = storedLimit
        languageServers = Self.load(LanguageServerPermissions.self, forKey: Key.languageServers, from: defaults) ?? LanguageServerPermissions()
        WorkspaceDisk.scanLegacyWorktreesDirectories(in: defaults)
        worktreesDirectory = WorkspaceDisk.storedWorktreesDirectory(in: defaults)
        scannedWorktreesDirectories = WorkspaceDisk.storedScannedWorktreesDirectories(in: defaults)
    }

    func addScannedWorktreesDirectory(_ url: URL) {
        guard !scannedWorktreesDirectories.contains(where: { $0.path == url.path }) else { return }
        scannedWorktreesDirectories.append(url.standardizedFileURL)
    }

    private func saveWorktreesDirectory() {
        if usesDefaultWorktreesDirectory { defaults.removeObject(forKey: WorkspaceDisk.worktreesDirectoryKey) }
        else { defaults.set(worktreesDirectory.path, forKey: WorkspaceDisk.worktreesDirectoryKey) }
    }

    private func saveScannedWorktreesDirectories() {
        if scannedWorktreesDirectories.isEmpty { defaults.removeObject(forKey: WorkspaceDisk.scannedWorktreesDirectoriesKey) }
        else { defaults.set(scannedWorktreesDirectories.map(\.path), forKey: WorkspaceDisk.scannedWorktreesDirectoriesKey) }
    }

    private func save(_ value: some Encodable, forKey key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key)
    }

    private static func load<Value: Decodable>(_ type: Value.Type, forKey key: String, from defaults: UserDefaults) -> Value? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
}
