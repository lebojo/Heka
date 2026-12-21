#if os(macOS)
import SwiftUI

struct WorkspaceSection: View {
    @Environment(EnvironmentStore.self) private var store

    @State private var isCreating = false

    var body: some View {
        Section {
            if let loadError = store.loadError {
                ErrorMessage(text: loadError)
                Button("Try Again") { store.retryLoading() }
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            ForEach(store.workspaces) { workspace in
                WorkspaceRow(workspace: workspace)
            }
            Button("New Workspace…") { isCreating = true }
                .disabled(!store.canCreateWorkspace)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .sheet(isPresented: $isCreating) { WorkspaceEditSheet() }
        } header: {
            Text("Workspaces")
        } footer: {
            Text("A workspace is a separate set of projects, folders and terminals inside one environment. Workspaces of an environment share its tools, agents and sign-ins. Deleting one moves its projects back to the environment’s main workspace and never deletes files.")
                .font(.caption).foregroundStyle(Color.textSecondary)
        }
    }
}
#endif
