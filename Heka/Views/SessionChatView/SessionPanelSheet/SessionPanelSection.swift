import SwiftUI

struct SessionPanelSection: View {
    let section: AgentPanel.Section
    let panelID: String

    var body: some View {
        Section {
            ForEach(section.items) { item in
                SessionPanelRow(item: item, panelID: panelID)
            }
        } header: {
            if let title = section.title {
                Text(verbatim: title)
            }
        } footer: {
            if let footer = section.footer {
                Text(verbatim: footer).font(Font.caption).foregroundStyle(Color.textSecondary)
            }
        }
    }
}
