import SwiftUI

struct RuntimeSessionBar: View {
    let agent: ConversationAgent
    let isBusy: Bool
    let continueInTerminal: () -> Void

    var body: some View {
        HStack(spacing: Spacing.m) {
            AgentLogo(agent: agent, size: IconSize.xs)
                .accessibilityHidden(true)
            Text("\(agent.title) runs in Heka’s native runtime and appears in Chat. This terminal is a separate shell.")
                .foregroundStyle(Color.textSecondary)
                .lineLimit(2)
                .padding(.trailing, Spacing.m + Spacing.s).frame(maxWidth: .infinity, alignment: .leading)
            Button("Continue in Terminal", action: continueInTerminal)
                .help(isBusy ? "Available once the agent’s turn has ended" : "Stop the native session and resume the conversation in this terminal")
        }
        .font(Font.caption)
        .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small)
        .padding(.horizontal, Spacing.l).padding(.vertical, Spacing.s)
        .frame(maxWidth: .infinity)
        .background(Material.bar)
    }
}
