#if os(macOS)
import SwiftUI

struct EnvironmentSynchronization: ViewModifier {
    @Environment(WorkspaceStore.self) private var store
    @Environment(FloatingTerminalStore.self) private var floating
    @Environment(EnvironmentStore.self) private var environments

    func body(content: Content) -> some View {
        content.onChange(of: environments.activeEnvironmentID, initial: true) { _, id in
            wireStores()
            store.switchEnvironment(to: id)
            floating.activate(environmentID: id, home: store.activeEnvironmentHome?.path ?? FileManager.default.homeDirectoryForCurrentUser.path)
        }
    }

    private func wireStores() {
        store.environmentName = { [environments] id in environments.environment(id)?.name }
        environments.activeAgentCount = { [store] id in store.activeAgentCount(in: id) }
    }
}
#endif
