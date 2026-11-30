import SwiftUI

struct SessionPasteSheet: View {
    let paste: ChatPaste

    var body: some View {
        SessionSheet(title: paste.token, content: SessionMarkdown(text: paste.markdown, style: .body))
    }
}
