import SwiftUI

struct SessionPanelHeader: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(SessionChat.self) private var chat

    let panel: AgentPanel

    var body: some View {
        HStack(spacing: Spacing.m) {
            HStack(spacing: Spacing.m) {
                Text(verbatim: panel.title).font(.headline).lineLimit(1)
                if chat.isPerformingPanel {
                    ProgressView().controlSize(.small)
                }
            }
            .padding(.trailing, Spacing.xl).frame(maxWidth: .infinity, alignment: .leading)
            ForEach(panel.actions) { action in
                SessionPanelActionButton(action: action, itemID: nil, panelID: panel.id)
            }
            Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
        }
        .padding()
    }
}
