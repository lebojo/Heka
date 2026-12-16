#if os(macOS)
import SwiftUI

struct WorkspaceWindow: View {
    @SceneStorage("windowSelection") private var storedSelection = ""

    @Environment(InstalledAgents.self) private var installedAgents
    @Environment(UsageStore.self) private var usage
    @Environment(EnvironmentController.self) private var environments

    @State private var window: WindowState

    let seed: WindowSeed
    let store: WorkspaceStore
    let gitActionQueues: GitActionQueues
    let delegate: ApplicationDelegate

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
            .onChange(of: window.persistedSelection) { _, id in storedSelection = id?.uuidString ?? "" }
    }

    init(seed: WindowSeed, store: WorkspaceStore, gitActionQueues: GitActionQueues, delegate: ApplicationDelegate) {
        self.seed = seed
        self.store = store
        self.gitActionQueues = gitActionQueues
        self.delegate = delegate
        _window = State(initialValue: store.makeWindow(for: seed))
    }

    private func appear() {
        store.register(window, for: seed)
        guard let restored = UUID(uuidString: storedSelection), store.context(for: restored) != nil else { return }
        window.selection.id = restored
    }
}
#endif
