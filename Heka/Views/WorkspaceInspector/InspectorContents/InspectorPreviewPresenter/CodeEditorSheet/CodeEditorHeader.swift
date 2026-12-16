#if os(macOS)
import SwiftUI

struct CodeEditorHeader: View {
    @State private var isGoingToLine = false

    let buffer: EditorBuffer
    let title: String
    let isEditable: Bool
    let url: URL
    let source: any InspectorSource
    let save: () -> Void
    let close: () -> Void

    var body: some View {
        HStack(spacing: Spacing.l) {
            HStack(spacing: Spacing.xs) {
                Text(title).font(.headline).lineLimit(1).truncationMode(.middle)
                if buffer.isDirty {
                    Image(systemName: "circle.fill").font(.caption2).foregroundStyle(Color.textSecondary)
                        .accessibilityLabel("Unsaved changes")
                }
                if !isEditable {
                    Text("Read Only").font(.caption).foregroundStyle(Color.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Go to Line", systemImage: "arrow.right.to.line") { isGoingToLine = true }
                .keyboardShortcut("l")
                .labelStyle(.iconOnly)
                .help("Go to Line (⌘L)")
                .popover(isPresented: $isGoingToLine, arrowEdge: .bottom) { GoToLinePopover(buffer: buffer) }
            if source.canOpenLocalFiles {
                Button("Open") { source.openLocalFile(url) }
            }
            if isEditable {
                Button("Save", action: save).keyboardShortcut("s").disabled(!buffer.isDirty)
            }
            Button("Close", action: close).keyboardShortcut(.cancelAction)
        }.padding()
    }
}
#endif
