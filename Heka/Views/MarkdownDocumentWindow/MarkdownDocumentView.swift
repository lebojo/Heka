import SwiftUI

struct MarkdownDocumentView: View {
    @AppStorage("markdownEditorMode") private var mode: MarkdownEditorMode = .preview

    @Binding var document: MarkdownDocument

    var body: some View {
        MarkdownEditor(text: $document.text, mode: mode)
            .frame(minWidth: Dimension.MarkdownDocument.minWidth, minHeight: Dimension.MarkdownDocument.minHeight)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    MarkdownModePicker(mode: $mode)
                }
            }
    }
}
