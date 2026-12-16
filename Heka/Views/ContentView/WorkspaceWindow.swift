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
    @Environment(UsageStore.self) private var usage
    @Environment(EnvironmentController.self) private var environments

    @State private var holder = WindowHolder()

    let seed: WindowSeed
    let store: WorkspaceStore
    let gitActionQueues: GitActionQueues
    let delegate: ApplicationDelegate

    private var window: WindowState { holder.window(for: seed, in: store) }

    private var monitorsInstalledAgents: Bool { store.hasVisibleWindow && window.isLeader }

    var body: some View {
        ContentView(store: store, window: window, gitActionQueues: gitActionQueues)
            .onAppear(perform: appear)
            .modifier(SheetSpaceProvider())
            .modifier(OnboardingPresenter(window: window))
            .modifier(EnvironmentSynchronization())
            .modifier(WorkspaceReopening(delegate: delegate))
            .environment(window)
            .environment(window.selection)
            .background(WindowAccessor(window: window, store: store))
            .task(id: monitorsInstalledAgents) { if monitorsInstalledAgents { await installedAgents.refresh() } }
            .task(id: monitorsInstalledAgents) { if monitorsInstalledAgents { await environments.monitorStates() } }
            .task(id: window.isLeader ? installedAgents.agents : nil) {
                if window.isLeader { await usage.setInstalled(installedAgents.agents) }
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
            window.selection.id = nil
        }
        store.register(window, for: seed)
        if let restored = UUID(uuidString: storedSelection), store.context(for: restored)?.environmentID == store.activeEnvironmentID {
            window.selection.id = restored
        }
        storedSelection = window.persistedSelection?.uuidString ?? "none"
    }
}
#endif
