import SwiftUI

struct MarkdownSheetHeader: View {
    @AppStorage("markdownEditorMode") private var mode: MarkdownEditorMode = .preview

    @Environment(\.isPaneEmbedded) private var isPaneEmbedded
    @Environment(\.isPaneFocused) private var isPaneFocused

    let title: String
    let isDirty: Bool
    let isEditable: Bool
    let url: URL
    let source: any InspectorSource
    let save: () -> Void
    let close: () -> Void

    var body: some View {
        HStack(spacing: Spacing.l) {
            HStack(spacing: Spacing.xs) {
                Text(title).font(.headline).lineLimit(1).truncationMode(.middle)
                if isDirty {
                    Image(systemName: "circle.fill").font(.caption2).foregroundStyle(Color.textSecondary)
                        .accessibilityLabel("Unsaved changes")
                }
            }
            .padding(.trailing, Spacing.xl + Spacing.xs).frame(maxWidth: .infinity, alignment: .leading)
            if isEditable {
                MarkdownModePicker(mode: $mode)
            }
            if source.canOpenLocalFiles {
                Button("Open") { source.openLocalFile(url) }
            }
            if isEditable {
                Button("Save", action: save).keyboardShortcut(isPaneEmbedded && !isPaneFocused ? nil : KeyboardShortcut("s")).disabled(!isDirty)
            }
            if !isPaneEmbedded { Button("Close", action: close).keyboardShortcut(.cancelAction) }
        }.padding()
    }
}
