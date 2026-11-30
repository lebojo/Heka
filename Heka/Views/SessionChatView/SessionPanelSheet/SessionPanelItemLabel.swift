import SwiftUI

struct SessionPanelItemLabel: View {
    let item: AgentPanel.Item

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            HStack(spacing: Spacing.s) {
                Text(verbatim: item.title).font(Font.label)
                ForEach(item.badges, id: \.self) { badge in
                    SessionPanelBadge(text: badge)
                }
            }
            if let subtitle = item.subtitle {
                Text(verbatim: subtitle)
                    .font(Font.caption)
                    .foregroundStyle(Color.textSecondary)
                    .lineLimit(2)
            }
        }
        .foregroundStyle(item.state == .disabled ? Color.textSecondary : Color.textPrimary)
    }
}
