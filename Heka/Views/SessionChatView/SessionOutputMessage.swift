import SwiftUI

struct SessionOutputMessage: View {
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(verbatim: title).font(Font.caption).foregroundStyle(Color.textSecondary)
            Text(verbatim: text.isEmpty ? "…" : text)
                .font(Font.chatOutput).textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
