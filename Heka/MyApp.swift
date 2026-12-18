import SwiftUI
import AppKit
import UserNotifications

@main enum HekaEntry {
    static func main() {
        if CommandLine.arguments.dropFirst().first == "--cli" {
            exit(AgentCLI.run(arguments: Array(CommandLine.arguments.dropFirst(2))))
        }
        if CommandLine.arguments.first.map({ URL(fileURLWithPath: $0).lastPathComponent }) == CommandLineInstaller.commandName {
            exit(AgentCLI.run(arguments: Array(CommandLine.arguments.dropFirst())))
        }
        WorkspaceDisk.isolateDebugState()
        AgentUIMigration.run()
        raiseOpenFileLimit()
        HekaApplication.main()
    }

    private static func raiseOpenFileLimit() {
        var limit = rlimit()
        guard getrlimit(RLIMIT_NOFILE, &limit) == 0 else { return }
        let target = min(limit.rlim_max, rlim_t(10_240))
        guard limit.rlim_cur < target else { return }
        limit.rlim_cur = target
        setrlimit(RLIMIT_NOFILE, &limit)
    }
}

@MainActor final class ApplicationDelegate: NSObject, NSApplicationDelegate {
    var store: WorkspaceStore?
    var floating: FloatingTerminalStore?
    var bridge: AgentBridge?
    var closeCommand: CloseTerminalCommand?
    var host: LocalHost?
    var gitActionQueues: GitActionQueues?
    var openWorkspace: (() -> Void)?
    var unsavedEdits: UnsavedEdits?
    var diffNotes: DiffNotes?
    var cloner: RepositoryCloner?
    var environments: EnvironmentController?
    var automations: AutomationEngine?
    var attention: AgentAttentionMonitor?
    var notifiedTerminal: UUID?

    private var finishingTermination = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !finishingTermination else { return .terminateLater }
        if unsavedEdits?.isEmpty == false || store?.paneEdits.isEmpty == false, !confirmsQuitWithUnsavedEdits() { return .terminateCancel }
        guard let store else { return .terminateNow }
        diffNotes?.prune(keeping: Set(store.projects.flatMap { $0.worktrees.map(\.id) }))
        if diffNotes?.isEmpty == false, !confirmsQuitWithUnsentNotes() { return .terminateCancel }
        let isRunningGitAction = gitActionQueues?.hasPendingAction == true
        let isChangingWorktrees = !store.busyProjects.isEmpty
        let isCloning = cloner?.isCloning == true
        let hasRunningEnvironments = environments?.hasRunningEnvironments == true
        let hasUnsavedEnvironments = environments?.store.hasUnsavedChanges == true
        if store.sessions.runningCount > 0 || isRunningGitAction || isChangingWorktrees || isCloning {
            let alert = NSAlert()
            alert.messageText = String(localized: "Quit Heka?")
            alert.informativeText = quitWarnings(isRunningGitAction: isRunningGitAction, isChangingWorktrees: isChangingWorktrees,
                                                 isCloning: isCloning, hasRunningTerminals: store.sessions.runningCount > 0)
            alert.addButton(withTitle: String(localized: "Quit"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        }
        guard store.sessions.runningCount > 0 || store.sessions.hasScrollbackToSave || store.hasUnsavedChanges || automations?.store.hasUnsavedChanges == true || store.coordination.hasUnsavedChanges || isChangingWorktrees || isCloning || hasRunningEnvironments
                || hasUnsavedEnvironments else {
            return .terminateNow
        }
        finishingTermination = true
        Task { @MainActor in
            await cloner?.stop(upTo: .seconds(30))
            await store.waitForGitOperations(upTo: .seconds(30))
            if store.sessions.runningCount > 0 { await store.sessions.refreshAgents() }
            store.beginTermination()
            let scrollbackError: (any Error)?
            do {
                try await store.sessions.saveScrollbacks(upTo: .seconds(3))
                scrollbackError = nil
            } catch { scrollbackError = error }
            try? await store.flushPersistence()
            if store.sessions.runningCount > 0 { await store.sessions.stopNativeRuntimes() }
            await environments?.stopAll(timeout: .seconds(10))
            do {
                repeat { try await store.flushPersistence() } while store.hasUnsavedChanges || store.coordination.hasUnsavedChanges
                try await environments?.store.flushPersistence()
                try await automations?.store.flushPersistence()
                if let scrollbackError { throw scrollbackError }
                sender.reply(toApplicationShouldTerminate: true)
            } catch {
                let quits = confirmsQuitWithoutSaving(error)
                finishingTermination = false
                if !quits {
                    store.cancelTermination()
                    store.errorMessage = String(localized: "Quitting was cancelled to keep unsaved changes. \(error.localizedDescription)")
                }
                sender.reply(toApplicationShouldTerminate: quits)
            }
        }
        return .terminateLater
    }

    private func confirmsQuitWithUnsavedEdits() -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Quit without saving your changes?")
        alert.informativeText = String(localized: "A file you’re editing in the inspector has unsaved changes. They will be lost if you quit.")
        alert.addButton(withTitle: String(localized: "Quit Anyway"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func confirmsQuitWithUnsentNotes() -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Quit without sending your diff notes?")
        alert.informativeText = String(localized: "You left notes on a diff that no agent has received. They will be lost if you quit.")
        alert.addButton(withTitle: String(localized: "Quit Anyway"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func confirmsQuitWithoutSaving(_ error: Error) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Your changes couldn’t be saved.")
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: String(localized: "Quit Anyway"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard !hasVisibleWindows, store?.windows.isEmpty != false, let openWorkspace else { return true }
        openWorkspace()
        return false
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if WorkspaceDisk.usesTestState { NSApp.dockTile.badgeLabel = "TEST" }
        #endif
        Task { await ComposerImageStore.pruneExpired() }
    }

    func applicationDidResignActive(_ notification: Notification) {
        store?.sessions.saveScrollbacksInBackground()
    }

    func applicationWillTerminate(_ notification: Notification) {
        automations?.stop()
        CommandRunner.terminateAll()
        LanguageServers.shared.terminateAll()
        attention?.stop()
        floating?.persist()
        store?.sessions.stopAll()
        bridge?.stop()
        host?.stop()
    }

    private func quitWarnings(isRunningGitAction: Bool, isChangingWorktrees: Bool, isCloning: Bool, hasRunningTerminals: Bool) -> String {
        let gitAction = isRunningGitAction ? String(localized: "A Git action is still running and will be interrupted.") : nil
        let clone = isCloning ? String(localized: "A repository is being cloned: Heka stops it and removes the partial folder before quitting.") : nil
        let worktrees = isChangingWorktrees ? String(localized: "A worktree is being created or deleted: Heka waits up to 30 seconds for it to finish.") : nil
        let terminals = hasRunningTerminals ? String(localized: "Terminals and their processes will be stopped. Your project organization will be kept and agent sessions will resume the next time you open Heka.") : nil
        return [gitAction, clone, worktrees, terminals].compactMap { $0 }.joined(separator: " ")
    }
}

struct HekaApplication: App {
    @NSApplicationDelegateAdaptor(ApplicationDelegate.self) private var delegate
    @State private var store: WorkspaceStore
    @State private var floating: FloatingTerminalStore
    @State private var environmentStore: EnvironmentStore
    @State private var slide = WorkspaceSlide()
    @State private var environments: EnvironmentController
    @State private var usage = UsageStore(providers: [])
    @State private var accounts: AgentAccountStore
    @State private var settings: SettingsStore
    @State private var host = LocalHost()
    @State private var installedAgents: InstalledAgents
    @State private var automations: AutomationEngine
    @State private var gitActionQueues = GitActionQueues()
    @State private var chatDrafts = ChatDrafts()
    @State private var dictation = DictationController(keys: DictationKeyMonitor(), recognizer: DictationRecognizers.make)
    @State private var unsavedEdits = UnsavedEdits()
    @State private var diffNotes = DiffNotes()
    @State private var cloner = RepositoryCloner()
    @State private var updates = AppUpdates(feed: AppUpdateGitHubFeed(), notifier: AppUpdateNotifier())

    init() {
        let store = WorkspaceStore()
        _store = State(initialValue: store)
        _floating = State(initialValue: FloatingTerminalStore(sessions: store.sessions))
        let environmentStore = EnvironmentStore()
        _environmentStore = State(initialValue: environmentStore)
        _environments = State(initialValue: EnvironmentController(store: environmentStore))
        let settings = SettingsStore()
        let installedAgents = InstalledAgents()
        _accounts = State(initialValue: AgentAccountStore())
        _settings = State(initialValue: settings)
        _installedAgents = State(initialValue: installedAgents)
        let launcher = WorkspaceAutomationLauncher(store: store, settings: settings, environments: environmentStore, installedAgents: installedAgents)
        let automationStore = AutomationStore()
        let engine = AutomationEngine(store: automationStore, launcher: launcher, fetchEvents: AutomationEventSource.fetch)
        engine.runLimit = { settings.automationRunLimit }
        _automations = State(initialValue: engine)
    }

    var body: some Scene {
        WindowGroup("Heka", id: "workspace", for: WindowSeed.self) { $seed in
            WorkspaceWindow(seed: seed, store: store, gitActionQueues: gitActionQueues, delegate: delegate)
                .environment(store)
                .environment(floating)
                .environment(usage)
                .environment(accounts)
                .environment(settings)
                .environment(installedAgents)
                .environment(chatDrafts)
                .environment(dictation)
                .environment(unsavedEdits)
                .environment(diffNotes)
                .environment(cloner)
                .environment(environmentStore)
                .environment(environments)
                .environment(slide)
                .onAppear { if delegate.store == nil { startWorkspace() } }
        } defaultValue: {
            WindowSeed()
        }
        .defaultSize(width: Dimension.Window.defaultWidth, height: Dimension.Window.defaultHeight)
        .windowToolbarStyle(.unified)
        .commands {
            AppUpdateCommands(updates: updates)
            CommandGroup(replacing: .newItem) {
                NewWindowButton()
                Button("Add Project…") { store.chooseProjects() }.keyboardShortcut(.addProject).disabled(!store.canImport)
                Button("Import Folder…") { store.chooseFolder() }.keyboardShortcut(.importFolder).disabled(!store.canImport)
            }
            RepositoryCloneCommand(isDisabled: !store.canImport)
            NewVirtualFolderCommand(isDisabled: !store.canImport)
            FloatingTerminalCommands(floating: floating)
            EnvironmentCommands(environments: environmentStore, slide: slide)
            DictationCommands(dictation: dictation, store: store)
            RevealInSidebarCommand(store: store)
            OpenBrowserCommand(store: store)
            AutomationsCommand()
            JumpAnywhereCommand()
            CommandGroup(replacing: .help) {
                OnboardingReplayButton(store: store)
                Button("Agent Commands") {
                    let alert = NSAlert()
                    alert.messageText = String(localized: "Control Heka from a Terminal")
                    alert.informativeText = AgentCLI.help
                    alert.runModal()
                }
            }
        }
        Window("Automations", id: AutomationsView.windowID) {
            AutomationsView()
                .environment(store)
                .environment(settings)
                .environment(installedAgents)
                .environment(accounts)
                .environment(automations)
        }
        .defaultSize(width: 900, height: 560)
        DocumentGroup(newDocument: MarkdownDocument()) { file in
            MarkdownDocumentView(document: file.$document, url: file.fileURL)
                .modifier(WorkspaceReopening(delegate: delegate))
                .onAppear { if delegate.store == nil { startWorkspace() } }
        }
        .defaultSize(width: Dimension.MarkdownDocument.defaultWidth, height: Dimension.MarkdownDocument.defaultHeight)
        Settings {
            SettingsView()
                .environment(settings)
                .environment(host)
                .environment(dictation)
                .environment(updates)
                .environment(store)
                .environment(floating)
                .environment(usage)
                .environment(accounts)
                .environment(environmentStore)
                .environment(environments)
                .environment(slide)
                .environment(installedAgents)
        }
    }

    private func startWorkspace() {
        delegate.store = store
        delegate.floating = floating
        delegate.host = host
        delegate.gitActionQueues = gitActionQueues
        delegate.unsavedEdits = unsavedEdits
        delegate.diffNotes = diffNotes
        delegate.cloner = cloner
        delegate.environments = environments
        dictation.terminals = store.sessions
        dictation.composers = chatDrafts
        delegate.automations = automations
        host.configure(store: store, settings: settings, installedAgents: installedAgents, environments: environmentStore,
                       gitActionQueues: gitActionQueues)
        store.sessions.makeNativeRuntime = { [settings] agent, environmentID, account in
            settings.agentLaunch.usesNativeRuntime(for: agent) ? AgentRuntimes.make(for: agent, in: environmentID, accountDirectory: account) : nil
        }
        store.sessions.activeAccount = { [accounts] agent, environmentID in
            environmentID == HekaEnvironment.mainID ? accounts.activeDirectory(for: agent) : nil
        }
        store.sessions.accountProblem = { [accounts] agent, directory in accounts.launchProblem(directory, for: agent) }
        store.sessions.reportProblem = { [store] in store.errorMessage = $0 }
        accounts.isInUse = { [store] in store.sessions.isUsing(accountDirectory: $0.directory) }
        usage.accounts = accounts
        accounts.changed = { [usage] agent in
            Task { await usage.activeAccountChanged(UsageProvider(agent)) }
        }
        accounts.accountsChanged = { list in Task { await ConversationIndex.shared.setAccounts(list) } }
        Task { await ConversationIndex.shared.setAccounts(accounts.accounts) }
        store.sessions.customAgents = { [settings] in settings.customAgents }
        store.isSSHEnvironment = { [environmentStore] id in environmentStore.environment(id)?.isSSH == true }
        store.sessions.environmentNames = { [environmentStore] id in environmentStore.environment(id)?.name }
        store.sessions.onSSHConnectionLost = { [environments] id in await environments.ssh.confirmLoss(id) }
        store.sessions.onCloseRemoteSession = { [environments] terminalID, environmentID in
            Task { await environments.ssh.closeSession(terminalID: terminalID, in: environmentID) }
        }
        store.sessions.skipsNativePermissions = { [settings] in settings.agentLaunch.skipsPermissions }
        store.sessions.scrollbackSettings = { [settings, store] in store.isReadOnly ? .disabled : settings.scrollback }
        store.sessions.scrollbackOwners = { [store] in
            Set(store.projects.flatMap(\.worktrees).flatMap(\.terminals).map(\.id)).union(FloatingTerminalStore.savedPaneIDs())
        }
        store.sessions.scrollbackFailed = { [store] message in store.errorMessage = message }
        if delegate.closeCommand == nil { delegate.closeCommand = CloseTerminalCommand(store: store, floating: floating) }
        if delegate.bridge == nil {
            do { delegate.bridge = try AgentBridge(store: store) }
            catch { store.errorMessage = error.localizedDescription }
        }
        delegate.bridge?.automations = automations
        automations.notify = { [store, weak automations] in AutomationNotifier.post(title: $0, body: $1, store: store) { automations?.failure = $0 } }
        automations.announceWaiting = { [store, weak automations] in AutomationNotifier.post(title: $0, body: $1, terminal: $2, store: store) { automations?.failure = $0 } }
        automations.start()
        environments.environmentDeleted = { [floating] id in
            floating.forgetEnvironment(id)
            Task { await CopilotRuntimeServers.discard(id) }
        }
        Task { await environments.prepareAvailability() }
        store.restoreSessions()
        if delegate.attention == nil { delegate.attention = AgentAttentionMonitor(store: store, settings: settings, automations: automations.store) }
        if let terminal = delegate.notifiedTerminal { delegate.showTerminal(terminal) }
        if !WorkspaceDisk.usesTestState { updates.startMonitoring() }
    }
}
