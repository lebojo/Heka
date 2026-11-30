import SwiftUI

struct SessionPanelActionsMenu: View {
    @Environment(SessionChat.self) private var chat

    let actions: [AgentPanel.Action]
    let itemID: String
    let panelID: String

    var body: some View {
        Menu {
            ForEach(actions) { action in
                SessionPanelActionButton(action: action, itemID: itemID, panelID: panelID)
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .buttonStyle(.borderless)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(chat.isPerformingPanel)
        .accessibilityLabel("Actions")
    }
}
