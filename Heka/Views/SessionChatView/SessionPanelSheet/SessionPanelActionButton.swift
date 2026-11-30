import SwiftUI

struct SessionPanelActionButton: View {
    @Environment(SessionChat.self) private var chat

    let action: AgentPanel.Action
    let itemID: String?
    let panelID: String

    var body: some View {
        Button(role: action.buttonRole) {
            chat.trigger(action, item: itemID, in: panelID)
        } label: {
            if let symbol = action.symbol {
                Label(action.title, systemImage: symbol)
            } else {
                Text(verbatim: action.title)
            }
        }
        .disabled(chat.isPerformingPanel)
    }
}
