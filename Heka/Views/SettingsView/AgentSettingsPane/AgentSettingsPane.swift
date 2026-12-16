import SwiftUI

struct AgentSettingsPane: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(InstalledAgents.self) private var installedAgents

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Picker("Default Agent", selection: Binding(get: { settings.agentLaunch.choiceID },
                                                           set: { settings.agentLaunch.choose($0, among: installedAgents.generic) })) {
                    ForEach(settings.agentLaunch.choices(among: ConversationAgent.allCases, generic: installedAgents.generic)) { choice in
                        Text(choice.title).tag(choice.id)
                    }
                }
            } footer: {
                Text("Agents that can’t take a prompt as an argument are not offered as the default agent.")
                    .font(.caption).foregroundStyle(Color.textSecondary)
            }
            Section("Launch the Agent Automatically") {
                Toggle(isOn: $settings.agentLaunch.onNewWorktree) {
                    Text("In a new worktree")
                    Text("The worktree’s first terminal starts directly in the agent.")
                }
                Toggle(isOn: $settings.agentLaunch.onNewTerminal) {
                    Text("In a new terminal")
                    Text("\(ShortcutAction.newTerminal.symbols) and the “New Terminal” buttons open the agent instead of a shell.")
                }
            }
            Section {
                Toggle(isOn: $settings.agentLaunch.skipsPermissions) {
                    Text("Without asking for permission")
                    Text(settings.agentLaunch.generic == nil ? settings.agentLaunch.agent.permissionBypassFlag : String(localized: "Only for Claude, Codex, Copilot and OpenCode"))
                        .font(.captionMono)
                }
                .disabled(settings.agentLaunch.generic != nil && !settings.agentLaunch.skipsPermissions)
            } footer: {
                Text("The agent runs commands and edits files without confirmation. Keep this for isolated worktrees.")
                    .font(.caption).foregroundStyle(Color.textSecondary)
            }
            Section {
                LabeledContent("Launch Command") {
                    Text(settings.agentLaunch.previewCommand).font(.code).textSelection(.enabled)
                }
            }
            AccountsSection()
            OtherAgentsSection()
            NativeRuntimeSection()
            AgentCommandSection()
        }
        .formStyle(.grouped)
    }
}
