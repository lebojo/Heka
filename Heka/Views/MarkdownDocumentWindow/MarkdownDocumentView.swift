import SwiftUI

struct MarkdownDocumentView: View {
    @AppStorage("markdownEditorMode") private var mode: MarkdownEditorMode = .preview

    @Binding var document: MarkdownDocument

    let url: URL?

    private var images: MarkdownImageScope? { url.map { MarkdownImageScope(document: $0, root: nil) } }

    var body: some View {
        MarkdownEditor(text: $document.text, mode: mode, images: images)
            .frame(minWidth: Dimension.MarkdownDocument.minWidth, minHeight: Dimension.MarkdownDocument.minHeight)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    MarkdownModePicker(mode: $mode)
                }
            }
    }
}
