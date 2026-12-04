#if os(macOS)
import SwiftUI

struct RevealInSidebarCommand: Commands {
    let store: WorkspaceStore

    var body: some Commands {
        CommandGroup(after: .sidebar) {
            Button("Reveal in Sidebar") { store.revealSelectedTerminal() }
                .keyboardShortcut(.revealInSidebar)
                .disabled(store.selectedContext == nil)
        }
    }
}
#endif
