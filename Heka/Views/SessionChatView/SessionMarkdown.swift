import SwiftUI
import Textual

struct SessionMarkdown: View {
    @State private var isSelectionLayoutRefreshed = false

    let text: String
    let style: Style
    var images: MarkdownImageLoader = MarkdownImageLoader(scope: nil, loadsRemote: false)

    private var webLinksOnly: OpenURLAction {
        OpenURLAction { url in ["http", "https"].contains(url.scheme) ? .systemAction : .discarded }
    }

    private var inlineStyle: InlineStyle {
        InlineStyle()
            .code(.monospaced, .backgroundColor(Color.fill.opacity(0.4)))
            .link(.foregroundColor(Color.accentColor))
    }

    var body: some View {
        StructuredText(text, parser: SessionMarkdownParser())
            .font(style.font)
            .foregroundStyle(style.color)
            .textual.inlineStyle(inlineStyle)
            .textual.codeBlockStyle(SessionCodeBlockStyle())
            .textual.tableStyle(SessionTableStyle())
            .textual.imageAttachmentLoader(images)
            .textual.textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.openURL, webLinksOnly)
            .offset(y: isSelectionLayoutRefreshed ? 0 : Dimension.Chat.selectionLayoutNudge)
            .task(id: text) {
                try? await Task.sleep(for: Motion.selectionLayoutRefresh)
                guard !Task.isCancelled else { return }
                isSelectionLayoutRefreshed.toggle()
            }
    }
}

extension SessionMarkdown {
    enum Style {
        case body, reasoning

        var font: Font { self == .reasoning ? Font.chatBody.italic() : Font.chatBody }
        var color: Color { self == .reasoning ? Color.textSecondary : Color.textPrimary }
    }
}
