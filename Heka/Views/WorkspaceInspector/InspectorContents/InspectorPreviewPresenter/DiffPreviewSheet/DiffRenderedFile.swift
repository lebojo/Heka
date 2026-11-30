import SwiftUI

struct DiffRenderedFile: View {
    let rendering: DiffRendering

    var body: some View {
        switch rendering {
        case .text(let content):
            VStack(spacing: 0) {
                if content.isTruncated {
                    TruncatedFileNotice()
                    Divider()
                }
                MarkdownPreview(text: content.text)
            }
            .background(Color.surface)
        case .failed(let message):
            ContentUnavailableView("File Unavailable", systemImage: "doc.questionmark", description: Text(message))
        case .unsupported:
            EmptyView()
        }
    }
}
