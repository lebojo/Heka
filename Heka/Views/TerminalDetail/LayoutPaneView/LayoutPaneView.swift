import SwiftUI

struct LayoutPaneView: View {
    @Environment(WindowState.self) private var window

    @State private var preview: InspectorPreview?

    let store: WorkspaceStore
    let pane: LayoutPane
    let worktree: TerminalContext.WorktreeInfo
    let isFocused: Bool
    let source: any InspectorSource

    private var inspectedWorktree: InspectedWorktree? {
        store.projects.first { $0.worktrees.contains { $0.id == worktree.id } }
            .map { InspectedWorktree(projectID: $0.id, worktreeID: worktree.id) }
    }

    var body: some View {
        VStack(spacing: 0) {
            LayoutPaneHeader(content: pane.content, isFocused: isFocused) { store.requestClosePane(pane.id) }
                .onTapGesture { window.focusPane(pane.id) }
                .terminalDragSource(pane.id)
            Divider()
            switch pane.content {
            case .diff, .file:
                PreviewPaneView(preview: $preview, paneID: pane.id, store: store, edits: store.paneEdits, focus: { window.focusPane(pane.id) }, content: pane.content, worktreePath: worktree.path, source: source)
            case .browser(let browser):
                BrowserPaneView(store: store, pane: pane, browser: browser, worktreeID: worktree.id)
            case .unsupported(let unsupported):
                UnsupportedPaneView(pane: unsupported)
            }
        }
        .environment(\.isPaneEmbedded, true)
        .environment(\.inspectedWorktree, inspectedWorktree)
        .environment(\.isPaneFocused, isFocused)
        .simultaneousGesture(TapGesture().onEnded { window.focusPane(pane.id) })
        .terminalDropZone(pane.id)
    }
}
