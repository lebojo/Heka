import SwiftUI

struct MarkdownEditor: View {
    @Binding var text: String

    let mode: MarkdownEditorMode
    var images: MarkdownImageScope?

    var body: some View {
        HStack(spacing: 0) {
            if mode.showsEditor {
                MarkdownSourceEditor(text: $text)
            }
            if mode == .split {
                Divider()
            }
            if mode.showsPreview {
                MarkdownPreview(text: text, images: images)
            }
        }
        .background(Color.surface)
    }
}
