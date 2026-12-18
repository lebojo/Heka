#if os(macOS)
import SwiftUI

@MainActor final class WindowHolder {
    private var made: WindowState?

    func window(for seed: WindowSeed, in store: WorkspaceStore) -> WindowState {
        if let made { return made }
        let window = store.makeWindow(for: seed)
        made = window
        return window
    }
}

struct WorkspaceWindow: View {
    @SceneStorage("windowSelection") private var storedSelection = ""

    @Environment(InstalledAgents.self) private var installedAgents
    @Environment(SettingsStore.self) private var settings
    @Environment(UsageStore.self) private var usage
    @Environment(EnvironmentController.self) private var environments
    @Environment(EnvironmentStore.self) private var environmentStore

    @State private var holder = WindowHolder()
    @State private var apps = McpAppHost()

    let seed: WindowSeed
    let store: WorkspaceStore
    let gitActionQueues: GitActionQueues
    let delegate: ApplicationDelegate

    private var window: WindowState { holder.window(for: seed, in: store) }

    private var monitorsInstalledAgents: Bool { store.hasVisibleWindow && window.isLeader }

    private var monitorsContainers: Bool { monitorsInstalledAgents && environments.hasContainerEnvironments }

    var body: some View {
        ContentView(store: store, window: window, gitActionQueues: gitActionQueues)
            .onAppear(perform: appear)
            .modifier(SheetSpaceProvider())
            .modifier(OnboardingPresenter(window: window))
            .modifier(EnvironmentSynchronization())
            .modifier(WorkspaceReopening(delegate: delegate))
            .environment(window)
            .environment(window.selection)
            .environment(apps)
            .onDisappear { apps.closeAll() }
            .background(WindowAccessor(window: window, store: store))
            .task(id: monitorsInstalledAgents ? store.activeEnvironmentID : nil) {
                guard monitorsInstalledAgents else { return }
                installedAgents.use(environment: environmentStore.environment(store.activeEnvironmentID) ?? .main)
                await installedAgents.refresh()
            }
            .task(id: monitorsContainers) { if monitorsContainers { await environments.monitorStates() } }
            .task(id: window.isLeader) { if window.isLeader { await environments.ssh.monitorWake() } }
            .task(id: window.isLeader ? settings.customAgents : nil) { if window.isLeader { installedAgents.setCustom(settings.customAgents) } }
            .task(id: window.isLeader ? installedAgents.host.agents : nil) {
                if window.isLeader { await usage.setInstalled(installedAgents.host.agents) }
            }
            .onChange(of: window.persistedSelection) { _, id in storedSelection = id?.uuidString ?? "none" }
    }

    init(seed: WindowSeed, store: WorkspaceStore, gitActionQueues: GitActionQueues, delegate: ApplicationDelegate) {
        self.seed = seed
        self.store = store
        self.gitActionQueues = gitActionQueues
        self.delegate = delegate
    }

    private func appear() {
        guard !window.isRegistered else { return }
        var seed = seed
        if !storedSelection.isEmpty {
            seed.takesOver = false
            let restored = UUID(uuidString: storedSelection).flatMap { store.context(for: $0)?.workspaceID == store.activeEnvironmentID ? $0 : nil }
            window.selection.id = restored
        }
        store.register(window, for: seed)
        storedSelection = window.persistedSelection?.uuidString ?? "none"
    }
}
#endif
