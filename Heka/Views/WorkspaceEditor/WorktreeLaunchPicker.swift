import SwiftUI

struct WorktreeLaunchPicker: View {
    @Binding var launch: AgentLaunch

    let agents: [ConversationAgent]
    var generic: [AgentDefinition] = []

    var body: some View {
        HStack(spacing: Spacing.s) {
            Toggle("Start with", isOn: $launch.onNewWorktree)
            Picker("Agent", selection: Binding(get: { launch.choiceID }, set: { launch.choose($0, among: generic) })) {
                ForEach(launch.choices(among: agents, generic: generic)) { choice in
                    Text(choice.title).tag(choice.id)
                }
            }
            .labelsHidden().fixedSize()
            .disabled(!launch.onNewWorktree)
        }
    }
}
