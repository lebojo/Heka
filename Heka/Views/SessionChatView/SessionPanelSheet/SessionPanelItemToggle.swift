import SwiftUI

struct SessionPanelItemToggle: View {
    @Environment(SessionChat.self) private var chat

    let item: AgentPanel.Item
    let panelID: String

    private var isOn: Binding<Bool> {
        Binding { item.state == .on } set: { _ in chat.trigger(primaryOf: item, in: panelID) }
    }

    var body: some View {
        Toggle(isOn: isOn) { Text(verbatim: item.title) }
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .disabled(item.primaryAction == nil || chat.isPerformingPanel)
    }
}
