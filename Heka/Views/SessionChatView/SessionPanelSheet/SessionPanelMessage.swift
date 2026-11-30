import SwiftUI

struct SessionPanelMessage: View {
    let text: String?
    let isMonospaced: Bool

    var body: some View {
        if let text {
            ScrollView {
                Text(verbatim: text)
                    .font(isMonospaced ? Font.chatOutput : Font.chatBody)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
            .background(Color.surface)
        } else {
            ContentUnavailableView("Nothing to Show", systemImage: "tray")
                .frame(maxHeight: .infinity)
        }
    }
}
