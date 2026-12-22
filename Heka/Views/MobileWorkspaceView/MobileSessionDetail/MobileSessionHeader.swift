import SwiftUI

struct MobileSessionHeader: View {
    let project: String
    let worktree: String
    let agent: TerminalAgent?

    var body: some View {
        HStack(spacing: Spacing.s) {
            HStack(spacing: Spacing.s) {
                Label(project, systemImage: "shippingbox")
                Image(systemName: "chevron.right")
                Label(worktree, systemImage: "arrow.triangle.branch")
            }
            .foregroundStyle(Color.textSecondary)
            .padding(.trailing, Spacing.l).frame(maxWidth: .infinity, alignment: .leading)
            if let agent {
                TerminalAgentLogo(agent: agent, size: IconSize.m)
                    .accessibilityLabel(agent.title)
            }
        }
        .font(Font.caption).lineLimit(1)
        .padding(.horizontal, Spacing.l).padding(.vertical, Spacing.m)
    }
}
