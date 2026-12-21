#if os(macOS)
import SwiftUI

struct MoveToWorkspaceMenu: View {
    @Environment(WorkspaceStore.self) private var store
    @Environment(EnvironmentStore.self) private var environments

    let projectID: UUID

    var body: some View {
        let targets = store.movableWorkspaces(for: projectID, among: environments.workspaces)
        if !targets.isEmpty {
            Menu("Move to Workspace", systemImage: "square.stack") {
                ForEach(targets) { target in
                    Button(target.name, systemImage: environments.displaySymbol(of: target).systemName) { move(to: target) }
                }
            }
        }
    }

    private func move(to target: HekaWorkspace) {
        do { try store.moveProject(projectID, toWorkspace: target) }
        catch { store.errorMessage = error.localizedDescription }
    }
}
#endif
