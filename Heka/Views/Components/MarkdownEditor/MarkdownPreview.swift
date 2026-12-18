import SwiftUI

struct MarkdownPreview: View {
    @State private var renderedText: String?
    @State private var loadsRemote = false

    let text: String
    var images: MarkdownImageScope?

    private var hasHeldRemoteImages: Bool {
        images != nil && !loadsRemote && MarkdownImageScope.hasRemoteImages(in: renderedText ?? text)
    }

    var body: some View {
        ScrollView {
            SessionMarkdown(text: renderedText ?? text, style: .body, images: MarkdownImageLoader(scope: images, loadsRemote: loadsRemote))
                .id(loadsRemote)
                .frame(maxWidth: Dimension.Chat.readableWidth, alignment: .leading)
                .padding(Spacing.xl)
                .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .top, spacing: 0) {
            if hasHeldRemoteImages { RemoteImagesBar { loadsRemote = true } }
        }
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
