import SwiftUI

struct SessionPanelContent: View {
    let panel: AgentPanel
    let sections: [AgentPanel.Section]
    let query: String

    var body: some View {
        if panel.sections.isEmpty {
            SessionPanelMessage(text: panel.message, isMonospaced: panel.isMonospaced)
        } else {
            List {
                if let message = panel.message {
                    Text(verbatim: message)
                        .font(panel.isMonospaced ? Font.chatOutput : Font.callout)
                        .foregroundStyle(Color.textSecondary)
                        .textSelection(.enabled)
                }
                ForEach(sections) { section in
                    SessionPanelSection(section: section, panelID: panel.id)
                }
                if sections.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
        }
    }
}
