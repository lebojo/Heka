import SwiftUI

struct PaneTargetDragSource: ViewModifier {
    @Environment(WorkspaceStore.self) private var store
    @Environment(\.inspectedWorktree) private var worktree
    @Environment(\.colorScheme) private var colorScheme

    let target: PaneTarget?

    func body(content: Content) -> some View {
        if let target {
            content.onDrag {
                guard !store.isReadOnly, let worktree, let root = store.worktreePath(worktree.worktreeID) else { return NSItemProvider() }
                let id = store.beginDragging(target.content(in: root), in: worktree.worktreeID)
                let provider = TerminalDragItem(terminalID: id).itemProvider
                if case .file(let url) = target { provider.registerObject(url as NSURL, visibility: .all) }
                return provider
            } preview: {
                DragPreview(title: target.title, systemImage: target.systemImage, color: Color.textSecondary, colorScheme: colorScheme)
            }
        } else {
            content
        }
    }
}
