import SwiftUI

struct CustomAgentRow: View {
    @Environment(SettingsStore.self) private var settings

    let agent: AgentDefinition
    let edit: () -> Void

    var body: some View {
        LabeledContent {
            Button("Edit", action: edit)
            Button("Remove", role: .destructive) {
                settings.customAgents.removeAll { $0.id == agent.id }
                if settings.agentLaunch.generic?.id == agent.id { settings.agentLaunch.generic = nil }
            }
        } label: {
            Label {
                Text(agent.name)
                Text(ShellWords.line(agent.command)).font(.captionMono)
            } icon: {
                AgentMonogram(agent: agent.reference, size: IconSize.m)
            }
        }
    }
}
