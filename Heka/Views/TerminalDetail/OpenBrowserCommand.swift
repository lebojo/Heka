#if os(macOS)
import SwiftUI

struct OpenBrowserCommand: Commands {
    let store: WorkspaceStore

    var body: some Commands {
        CommandGroup(after: .sidebar) {
            Button("Open Browser") {
                guard let current = store.selectedContext else { return }
                store.openBrowser(in: current.worktree.id)
            }
            .keyboardShortcut(.openBrowser)
            .disabled(store.selectedContext == nil || store.isReadOnly)
        }
    }
}
#endif
