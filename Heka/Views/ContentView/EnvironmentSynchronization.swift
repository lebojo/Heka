#if os(macOS)
import SwiftUI

struct EnvironmentSynchronization: ViewModifier {
    @Environment(WorkspaceStore.self) private var store
    @Environment(FloatingTerminalStore.self) private var floating
    @Environment(EnvironmentStore.self) private var environments

    func body(content: Content) -> some View {
        content
            .onChange(of: environments.configuration.environments.map(\.id), initial: true) { _, ids in
                wireStores()
                if !environments.isReadOnly { store.releaseUnknownWorkspaces(known: Set(ids)) }
            }
            .onChange(of: environments.activeEnvironmentID, initial: true) { _, id in
                wireStores()
                store.switchEnvironment(to: id)
                floating.activate(workspaceID: id, environmentID: store.activeExecutionID,
                                  home: store.activeEnvironmentHome?.path ?? FileManager.default.homeDirectoryForCurrentUser.path)
            }
    }

    private func wireStores() {
        store.environmentName = { [environments] id in environments.environment(id)?.name }
        store.executionEnvironment = { [environments] id in environments.executionID(of: id) }
        environments.activeAgentCount = { [store] id in store.activeAgentCount(in: id) }
    }
}
#endif
