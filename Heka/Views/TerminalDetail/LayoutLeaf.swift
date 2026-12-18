import SwiftUI

struct LayoutLeaf: View {
    let store: WorkspaceStore
    let worktree: TerminalContext.WorktreeInfo
    let leaf: TerminalLayout
    let isFocused: Bool
    let isSplit: Bool
    let source: any InspectorSource

    var body: some View {
        switch leaf {
        case .terminal(let id):
            if let context = store.context(for: id) {
                TerminalPane(store: store, context: context, isFocused: isFocused, isSplit: isSplit)
            }
        case .pane(let pane):
            LayoutPaneView(store: store, pane: pane, worktree: worktree, isFocused: isFocused, source: source)
        case .split:
            EmptyView()
        }
    }
}
