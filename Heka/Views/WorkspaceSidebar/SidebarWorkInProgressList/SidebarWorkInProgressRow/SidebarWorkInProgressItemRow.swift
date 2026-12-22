import SwiftUI

struct SidebarWorkInProgressItemRow: View {
    @Environment(SidebarStore.self) private var store
    @Environment(WindowSelection.self) private var window

    let item: WorkInProgressItem

    private var isSelected: Bool { window.id == item.id }

    var body: some View {
        Button { window.id = item.id } label: {
            HStack(spacing: Spacing.s) {
                TerminalIcon(agent: item.agent)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(item.name).lineLimit(1)
                    Text(item.worktreeName)
                        .font(Font.s).foregroundStyle(Color.textSecondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, Spacing.xxs).padding(.horizontal, Spacing.xs)
            .background(isSelected ? Color.selectionFill : .clear, in: RoundedRectangle(cornerRadius: Radius.s))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(item.location)
        .accessibilityLabel(item.name)
        .accessibilityValue(item.location)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
