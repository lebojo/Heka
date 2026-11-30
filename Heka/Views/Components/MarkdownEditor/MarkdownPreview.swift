import SwiftUI

struct MarkdownPreview: View {
    @State private var renderedText: String?

    let text: String

    var body: some View {
        ScrollView {
            SessionMarkdown(text: renderedText ?? text, style: .body)
                .frame(maxWidth: Dimension.Chat.readableWidth, alignment: .leading)
                .padding(Spacing.xl)
                .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: text) {
            guard renderedText != nil else {
                renderedText = text
                return
            }
            try? await Task.sleep(for: Motion.previewRefreshDelay)
            guard !Task.isCancelled else { return }
            renderedText = text
        }
    }
}
