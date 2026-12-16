import SwiftUI

struct AgentShortcutBar: View {
    let agents: [TerminalAgent]
    let resumable: Set<String>
    let launch: (TerminalAgent, Bool) -> Void

    var body: some View {
        HStack(spacing: Spacing.s) {
            ForEach(agents) { agent in
                Button { launch(agent, false) } label: {
                    Label {
                        Text(agent.title)
                    } icon: {
                        TerminalAgentLogo(agent: agent, size: IconSize.xs)
                    }
                }
                .accessibilityLabel("Launch \(agent.title)")
                .contextMenu {
                    if resumable.contains(agent.id) { Button("Resume the Last Session of \(agent.title)") { launch(agent, true) } }
                }
            }
            Spacer(minLength: 0)
        }
        .font(Font.caption)
        .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small)
        .padding(.horizontal, Spacing.l).padding(.vertical, Spacing.s)
        .frame(maxWidth: .infinity)
        .background(Material.bar)
    }
}
