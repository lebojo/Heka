import SwiftUI

struct SessionPanelConfirmButtons: View {
    @Environment(SessionChat.self) private var chat

    let action: AgentPanel.Action

    var body: some View {
        Button(role: action.buttonRole) { chat.confirmPanelPrompt() } label: { Text(verbatim: action.title) }
        Button("Cancel", role: .cancel) { chat.panelPrompt = nil }
    }
}
