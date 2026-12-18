#if os(macOS)
import SwiftUI

struct CodeEditorHeader: View {
    @Environment(\.isPaneEmbedded) private var isPaneEmbedded
    @Environment(\.isPaneFocused) private var isPaneFocused

    @State private var isGoingToLine = false

    let buffer: EditorBuffer
    let title: String
    let isEditable: Bool
    let canGoBack: Bool
    let url: URL
    let source: any InspectorSource
    let back: () -> Void
    let save: () -> Void
    let close: () -> Void

    private var ownsShortcuts: Bool { !isPaneEmbedded || isPaneFocused }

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
            if canGoBack {
                Button("Back", systemImage: "chevron.backward", action: back)
                    .keyboardShortcut(ownsShortcuts ? KeyboardShortcut("[") : nil)
                    .labelStyle(.iconOnly)
                    .help("Back to the previous file (⌘[)")
            }
            Button("Go to Line", systemImage: "arrow.right.to.line") { isGoingToLine = true }
                .keyboardShortcut(ownsShortcuts ? KeyboardShortcut("l") : nil)
                .labelStyle(.iconOnly)
                .help("Go to Line (⌘L)")
                .popover(isPresented: $isGoingToLine, arrowEdge: .bottom) { GoToLinePopover(buffer: buffer) }
            if source.canOpenLocalFiles {
                Button("Open") { source.openLocalFile(url) }
            }
            if isEditable {
                Button("Save", action: save).keyboardShortcut(ownsShortcuts ? KeyboardShortcut("s") : nil).disabled(!buffer.isDirty)
            }
            if !isPaneEmbedded { Button("Close", action: close).keyboardShortcut(.cancelAction) }
        }.padding()
    }
}
#endif
