import SwiftUI

struct TerminalDragSource: ViewModifier {
    @Environment(WorkspaceStore.self) private var store
    @Environment(\.colorScheme) private var colorScheme

    let terminalID: UUID

    private var title: String { store.pane(terminalID)?.content.title ?? store.context(for: terminalID)?.terminal.name ?? TerminalRecord.defaultName }
    private var systemImage: String { store.pane(terminalID)?.content.systemImage ?? "terminal" }

    func body(content: Content) -> some View {
        content.onDrag {
            guard !store.isReadOnly else { return NSItemProvider() }
            store.beginDragging(terminalID)
            return TerminalDragItem(terminalID: terminalID).itemProvider
        } preview: {
            DragPreview(title: title, systemImage: systemImage, color: Color.textSecondary, colorScheme: colorScheme)
        }
    }
}
