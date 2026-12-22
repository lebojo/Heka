#if os(macOS)
import SwiftUI

struct EnvironmentSynchronization: ViewModifier {
    @Environment(WorkspaceStore.self) private var store
    @Environment(FloatingTerminalStore.self) private var floating
    @Environment(EnvironmentStore.self) private var environments
    @Environment(WorkspaceSlide.self) private var slide

    func body(content: Content) -> some View {
        content
            .onChange(of: environments.workspaces.map(\.id), initial: true) { _, ids in
                wireStores()
                floating.adoptTabs(of: environments.workspaces)
                if !environments.isReadOnly { store.releaseUnknownWorkspaces(known: Set(ids)) }
            }
            .onChange(of: environments.activeWorkspaceID, initial: true) { _, id in
                wireStores()
                store.switchEnvironment(to: id)
                floating.activate(environmentID: store.activeExecutionID,
                                  home: store.activeEnvironmentHome?.path ?? FileManager.default.homeDirectoryForCurrentUser.path)
            }
    }

    private func wireStores() {
        store.environmentName = { [environments] id in environments.environment(id)?.name ?? environments.workspace(id)?.name }
        store.workspaceName = { [environments] id in environments.workspace(id)?.name }
        store.executionEnvironment = { [environments] id in environments.executionID(of: id) }
        store.showWorkspace = { [environments, slide] id in slide.go(to: id, in: environments) }
        environments.activeAgentCount = { [store] id in store.activeAgentCount(in: id) }
    }
}
#endif
