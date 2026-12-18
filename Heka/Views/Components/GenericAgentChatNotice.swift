import SwiftUI

struct GenericAgentChatNotice: View {
    let agent: GenericAgent

    var body: some View {
        Label {
            Text("Chat isn’t available for \(agent.name): its output is shown in the terminal.")
        } icon: {
            AgentMonogram(agent: agent, size: IconSize.xs)
        }
        .font(Font.caption)
        .foregroundStyle(Color.textSecondary)
        .padding(.horizontal, Spacing.l).padding(.vertical, Spacing.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Material.bar)
    }
}
