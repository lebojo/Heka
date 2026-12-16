#if os(macOS)
import SwiftUI

struct JumpPaletteRow: View {
    let item: JumpItem
    let isSelected: Bool

    var body: some View {
        HStack(spacing: Spacing.m) {
            Group {
                if item.isTerminal {
                    TerminalIcon(agent: item.agent)
                } else {
                    Image(systemName: item.symbol).font(Font.l).foregroundStyle(Color.textSecondary).accessibilityHidden(true)
                }
            }
            .frame(width: IconSize.l)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(item.title).font(Font.l).foregroundStyle(Color.textPrimary).lineLimit(1)
                if !item.subtitle.isEmpty {
                    Text(item.subtitle).font(Font.s).foregroundStyle(Color.textSecondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let status = item.status {
                AgentStatusBadge(title: status.title, color: status.color)
            } else if let shortcut = item.shortcut {
                Text(shortcut).font(Font.s).foregroundStyle(Color.textTertiary)
            }
        }
        .padding(.horizontal, Spacing.m)
        .padding(.vertical, Spacing.s)
        .background(isSelected ? Color.selectionFill : .clear, in: RoundedRectangle(cornerRadius: Radius.m))
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
#endif
