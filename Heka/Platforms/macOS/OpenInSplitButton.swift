import SwiftUI

struct OpenInSplitButton: View {
    @Environment(WorkspaceStore.self) private var store
    @Environment(\.inspectedWorktree) private var worktree

    let target: PaneTarget

    var body: some View {
        Button(action: open) { Label("Open in Split", systemImage: "rectangle.split.2x1") }
            .help("Open in Split")
            .disabled(worktree == nil || store.isReadOnly)
    }

    private func open() {
        guard let worktree, let root = store.worktreePath(worktree.worktreeID) else { return }
        store.openPane(target.content(in: root), in: worktree.worktreeID)
    }
}
