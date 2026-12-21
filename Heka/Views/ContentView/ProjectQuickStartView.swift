#if os(macOS)
import SwiftUI

struct ProjectQuickStartView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(InstalledAgents.self) private var installedAgents

    @State private var prompt = ""
    @State private var choiceID: String?
    @State private var isStarting = false

    let store: WorkspaceStore
    let project: Project

    private var launch: AgentLaunch {
        var launch = settings.agentLaunch
        if let choiceID { launch.choose(choiceID, among: installedAgents.generic) }
        return launch
    }

    private var choices: [AgentChoice] {
        launch.choices(among: installedAgents.agents.isEmpty ? ConversationAgent.allCases : installedAgents.agents, generic: installedAgents.generic)
    }

    private var trimmedPrompt: String { prompt.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        HStack(spacing: Spacing.l) {
            TextField("What are we working on today?", text: $prompt)
                .textFieldStyle(.roundedBorder)
                .onSubmit(start)
            Picker("Agent", selection: Binding(get: { launch.choiceID }, set: { choiceID = $0 })) {
                ForEach(choices) { choice in Text(choice.title).tag(choice.id) }
            }
            .labelsHidden()
            .fixedSize()
        }
        .disabled(isStarting)
        .frame(maxWidth: Dimension.TaskSheet.width)
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.surface)
        .navigationTitle(project.name)
    }

    private func start() {
        guard !trimmedPrompt.isEmpty, !isStarting else { return }
        let text = trimmedPrompt
        let launch = launch
        guard launch.onNewWorktree, GitRepository.containing(project.path) != nil else {
            guard let worktree = project.worktreeForNewTerminal(avoiding: []) else { return }
            store.runAgent(prompt: text, name: launch.title, projectID: project.id, worktreeID: worktree.id, launch: launch)
            return
        }
        isStarting = true
        Task {
            let branches = await store.availableBranches(projectID: project.id)
            let existing = Set(branches.map(\.name)).union(project.worktrees.map(\.name))
            let branch = WorkItemBranch.proposal(forPrompt: text, existing: existing)
            do {
                try await store.startWork(projectID: project.id, branch: branch, remote: branches.first { $0.name == branch }?.remote,
                                          launch: launch, prompt: text)
            }
            catch { store.report(error) }
            isStarting = false
        }
    }
}
#endif
