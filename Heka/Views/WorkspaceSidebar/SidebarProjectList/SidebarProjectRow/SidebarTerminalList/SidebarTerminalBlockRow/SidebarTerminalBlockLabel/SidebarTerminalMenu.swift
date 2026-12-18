import SwiftUI

struct SidebarTerminalMenu: View {
    @Environment(SidebarStore.self) private var store
    @Environment(WorkspacePresentation.self) private var presentation

    let terminal: TerminalRecord

    var body: some View {
        Button("Rename…", systemImage: "pencil") { presentation.sheet = .rename(terminal.id, terminal.name) }
        if terminal.hasCustomName {
            Button("Use Conversation Name", systemImage: "bubble.left") { store.useAutomaticName(terminal.id) }
        }
        #if os(macOS)
        OpenInNewWindowButton(title: "Open Terminal in New Window", terminalID: terminal.id)
        Button("Coordination…", systemImage: "point.3.connected.trianglepath.dotted") { presentation.coordinationTerminal = terminal.id }
        #endif
        Divider()
        RemovalButton(removal: .terminal(terminal.id), placement: .menu)
    }
}
