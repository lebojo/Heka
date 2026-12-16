import SwiftUI

struct NativeRuntimeSection: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(EnvironmentStore.self) private var environments

    private var agents: [ConversationAgent] { AgentRuntimes.supported }

    private var hasContainerEnvironments: Bool { environments.environments.contains(where: \.isContainer) }

    private var hasSSHEnvironments: Bool { environments.environments.contains(where: \.isSSH) }

    var body: some View {
        if !agents.isEmpty {
            Section {
                ForEach(agents) { agent in
                    Toggle(isOn: Bindable(settings).agentLaunch[nativeRuntime: agent]) {
                        Text(agent.title)
                        if hasContainerEnvironments, !AgentRuntimes.environmentAgents.contains(agent) {
                            Text("Not available in environments yet")
                        }
                        if hasSSHEnvironments {
                            Text("Not available on SSH hosts yet")
                        }
                    }
                }
            } header: {
                Text("Native Runtime (Experimental)")
            } footer: {
                Text("Agents launched from Chat run in their own runtime instead of the terminal: Chat shows their tools and asks for approvals on the Mac and on paired devices. Agents started by hand in Terminal keep working as before.")
                    .font(.caption).foregroundStyle(Color.textSecondary)
            }
        }
    }
}
