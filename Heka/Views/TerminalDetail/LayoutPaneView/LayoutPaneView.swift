import SwiftUI

struct LayoutPaneView: View {
    @Environment(UnsavedEdits.self) private var unsavedEdits: UnsavedEdits?

    @State private var preview: InspectorPreview?
    @State private var isConfirmingClose = false

    let store: WorkspaceStore
    let pane: LayoutPane
    let worktree: TerminalContext.WorktreeInfo
    let isFocused: Bool
    let source: any InspectorSource

    private var hasUnsavedEdits: Bool { preview.map { unsavedEdits?.editors.contains($0.id) == true } ?? false }

    var body: some View {
        VStack(spacing: 0) {
            LayoutPaneHeader(content: pane.content, isFocused: isFocused) { store.requestClosePane(pane.id) }
                .onTapGesture { store.focusPane(pane.id) }
                .terminalDragSource(pane.id)
            Divider()
            switch pane.content {
            case .diff, .file:
                PreviewPaneView(preview: $preview, content: pane.content, worktreePath: worktree.path, source: source)
            case .unsupported(let unsupported):
                UnsupportedPaneView(pane: unsupported)
            }
        }
        .environment(\.isPaneEmbedded, true)
        .simultaneousGesture(TapGesture().onEnded { store.focusPane(pane.id) })
        .onChange(of: store.paneCloseRequest) { _, request in
            guard request == pane.id else { return }
            store.paneCloseRequest = nil
            if hasUnsavedEdits { isConfirmingClose = true } else { store.closePane(pane.id) }
        }
        .confirmationDialog("Close “\(pane.content.title)” without saving?", isPresented: $isConfirmingClose, titleVisibility: .visible) {
            Button("Discard Changes", role: .destructive) { store.closePane(pane.id) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Your changes to this file will be lost if you close the pane.") }
        .terminalDropZone(pane.id)
    }
}
