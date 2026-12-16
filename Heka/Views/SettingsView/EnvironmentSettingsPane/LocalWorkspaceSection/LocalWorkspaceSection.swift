#if os(macOS)
import SwiftUI

struct LocalWorkspaceSection: View {
    @Environment(EnvironmentStore.self) private var store

    @State private var isCreating = false

    var body: some View {
        Section {
            if let loadError = store.loadError {
                ErrorMessage(text: loadError)
                Button("Try Again") { store.retryLoading() }
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            if store.localWorkspaces.isEmpty {
                Text("A workspace is a separate set of projects, folders and terminals on This Mac, such as Work or Personal. Slide between workspaces from the sidebar.")
                    .foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(store.localWorkspaces) { environment in
                LocalWorkspaceRow(environment: environment)
            }
            Button("New Workspace…") { isCreating = true }
                .disabled(!store.canCreateWorkspace)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .sheet(isPresented: $isCreating) { LocalWorkspaceEditor() }
        } header: {
            Text("Workspaces")
        } footer: {
            Text("Workspaces share This Mac’s tools, agents and sign-ins. Deleting one moves its projects back to This Mac and never deletes files.")
                .font(.caption).foregroundStyle(Color.textSecondary)
        }
    }
}
#endif
