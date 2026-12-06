import SwiftUI

struct SidebarTerminalBlockLabel: View {
    @Environment(SidebarStore.self) private var store

    let block: SidebarTerminalBlock

    private var tag: UUID { block.isSplit ? block.selectionTag(for: store.selection) : block.id }

    var body: some View {
        HStack(spacing: 0) {
            if let terminal = block.singleTerminal {
                SidebarSingleTerminalLabel(terminal: terminal)
            } else {
                SidebarSplitBlockLabel(block: block)
            }
        }
        #if os(macOS)
        .background(Color.accentColor.opacity(store.highlightedBlockID == block.id ? 0.35 : 0), in: RoundedRectangle(cornerRadius: Radius.s))
        #endif
        .tag(tag)
        .contextMenu {
            if let terminal = block.singleTerminal { SidebarTerminalMenu(terminal: terminal) }
        }
        .swipeActions(edge: .trailing) {
            if let terminal = block.singleTerminal { RemovalButton(removal: .terminal(terminal.id), placement: .swipe) }
        }
    }
}
