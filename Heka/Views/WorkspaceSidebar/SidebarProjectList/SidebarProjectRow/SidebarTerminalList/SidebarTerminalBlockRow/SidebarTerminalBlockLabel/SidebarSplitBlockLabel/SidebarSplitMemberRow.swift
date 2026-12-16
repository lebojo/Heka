import SwiftUI

struct SidebarSplitMemberRow: View {
    @Environment(SidebarStore.self) private var store
    @Environment(WindowSelection.self) private var window

    let terminal: TerminalRecord
    let isFocused: Bool

    var body: some View {
        Button { window.id = terminal.id } label: {
            SidebarTerminalLabel(name: terminal.name, summary: store.terminalSummary(terminal.id), attention: store.coordinationAttention(terminal.id))
                .fontWeight(isFocused ? .semibold : nil)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isFocused ? .isSelected : [])
        #if os(macOS)
        .terminalDragSource(terminal.id)
        #endif
        .contextMenu { SidebarTerminalMenu(terminal: terminal) }
    }
}
