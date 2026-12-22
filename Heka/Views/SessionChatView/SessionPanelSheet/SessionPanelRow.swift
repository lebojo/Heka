import SwiftUI

struct SessionPanelRow: View {
    @Environment(SessionChat.self) private var chat

    @State private var isExpanded = false

    let item: AgentPanel.Item
    let panelID: String

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(spacing: Spacing.m) {
                SessionPanelItemStatus(state: item.state)
                SessionPanelItemLabel(item: item)
                    .contentShape(.rect)
                    .onTapGesture { if item.isTappable { chat.trigger(primaryOf: item, in: panelID) } }
                    .padding(.trailing, Spacing.xl).frame(maxWidth: .infinity, alignment: .leading)
                if item.detail != nil {
                    SessionPanelDisclosureButton(isExpanded: $isExpanded)
                }
                if item.isToggle {
                    SessionPanelItemToggle(item: item, panelID: panelID)
                }
                if !item.actions.isEmpty {
                    SessionPanelActionsMenu(actions: item.actions, itemID: item.id, panelID: panelID)
                }
            }
            if isExpanded, let detail = item.detail {
                Text(verbatim: detail)
                    .font(Font.code)
                    .foregroundStyle(Color.textSecondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, Spacing.xxs)
        .contextMenu {
            ForEach(item.actions) { action in
                SessionPanelActionButton(action: action, itemID: item.id, panelID: panelID)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(item.isTappable ? .isButton : [])
        .accessibilityAddTraits(item.state == .selected ? .isSelected : [])
    }
}
