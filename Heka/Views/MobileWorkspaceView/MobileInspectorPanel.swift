import SwiftUI

struct MobileInspectorPanel: View {
    let store: MobileWorkspaceStore

    var body: some View {
        if let context = store.context {
            WorkspaceInspector(context: context,
                               source: MobileInspectorSource(hostID: store.selectedHostID, worktree: context.worktree.id, store: store))
                .alert("Couldn’t Complete the Operation", isPresented: Bindable(store).actionError.isPresent) {
                    Button("OK") { store.actionError = nil }
                } message: { Text(store.actionError ?? "") }
        } else {
            ContentUnavailableView("No Terminal Selected", systemImage: "sidebar.right")
        }
    }
}
