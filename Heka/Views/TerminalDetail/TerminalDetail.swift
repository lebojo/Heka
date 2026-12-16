import AppKit
import SwiftUI

struct TerminalDetail: View {
    @Environment(WindowState.self) private var window

    let store: WorkspaceStore
    let context: TerminalContext
    let source: any InspectorSource

    private var layout: TerminalLayout { store.layout(for: context.terminal.id) }
    private var panes: [UUID: LayoutLeaf] {
        let layout = layout
        let focused = window.focusedLayoutPane ?? context.terminal.id
        return layout.leaves.reduce(into: [:]) { panes, leaf in
            panes[leaf.id] = LayoutLeaf(store: store, worktree: context.worktree, leaf: leaf, isFocused: leaf.id == focused,
                                        isSplit: layout.isSplit, source: source)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            TerminalHeader(store: store, context: context)

            Divider()

            TerminalLayoutView(layout: layout, panes: panes)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()
            TerminalFooter(session: store.sessions.session(context.terminal.id), path: context.worktree.path)
        }
        .background(Color.surface)
        .navigationTitle(context.terminal.name)
    }
}
