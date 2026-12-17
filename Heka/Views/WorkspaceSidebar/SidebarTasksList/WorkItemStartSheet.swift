#if os(macOS)
import SwiftUI

struct WorkItemStartSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(WorkspaceStore.self) private var store
    @Environment(SettingsStore.self) private var settings
    @Environment(InstalledAgents.self) private var installedAgents

    @State private var projectID: UUID?
    @State private var branch = ""
    @State private var isBranchEdited = false
    @State private var launch = AgentLaunch()
    @State private var prompt = ""
    @State private var branches: [BranchSuggestion] = []
    @State private var isSubmitting = false
    @State private var submission: Task<Void, Never>?
    @State private var error: String?

    let start: WorkItemStart

    private var item: WorkItem { start.item }
    private var projects: [Project] { store.visibleProjects }
    private var trimmedBranch: String { branch.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var existingNames: Set<String> { Set(branches.map(\.name)) }

    private var choices: [AgentChoice] {
        launch.choices(among: installedAgents.agents.isEmpty ? ConversationAgent.allCases : installedAgents.agents, generic: installedAgents.generic)
    }

    private var branchNotice: String? {
        if !trimmedBranch.isEmpty, !WorkItemBranch.isValid(trimmedBranch) {
            return String(localized: "This isn’t a valid Git branch name.")
        }
        if item.headBranch != nil, !branches.isEmpty, !existingNames.contains(trimmedBranch) {
            return String(localized: "This branch isn’t on this Mac yet: the worktree would start a new branch of this name, without the pull request’s code. Fetch the remotes of the project first.")
        }
        if item.headBranch == nil, existingNames.contains(trimmedBranch) {
            return String(localized: "This branch already exists: the worktree will open it as it is.")
        }
        return nil
    }

    private var canStart: Bool {
        projectID != nil && WorkItemBranch.isValid(trimmedBranch) && !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !isSubmitting && !store.isReadOnly
    }

    private var branchBinding: Binding<String> {
        Binding(get: { branch }, set: { branch = $0; isBranchEdited = true })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            Label("Start Work on a Task", systemImage: "play").font(Font.sheetTitle)
            Text("\(item.identifier) \(item.title)").font(Font.callout).foregroundStyle(Color.textSecondary).lineLimit(2)
            if projects.isEmpty, store.isSSHEnvironment(store.activeExecutionID) {
                Text("Start Work needs a project, and SSH hosts don’t support projects yet. Switch to This Mac or a container workspace.")
                    .font(Font.callout).foregroundStyle(Color.danger)
            }
            Form {
                Picker("Project", selection: $projectID) {
                    ForEach(projects) { project in Text(project.name).tag(Optional(project.id)) }
                }
                .disabled(start.projectID != nil)
                TextField("Branch", text: branchBinding)
                    .disabled(isSubmitting)
                Picker("Agent", selection: Binding(get: { launch.choiceID }, set: { launch.choose($0, among: installedAgents.generic) })) {
                    ForEach(choices) { choice in Text(choice.title).tag(choice.id) }
                }
            }
            .formStyle(.columns)
            .disabled(isSubmitting)
            if let branchNotice {
                Text(branchNotice).font(Font.callout).foregroundStyle(Color.textSecondary)
            }
            TextEditor(text: $prompt)
                .font(.code)
                .frame(minHeight: Dimension.TaskSheet.promptHeight)
                .overlay { RoundedRectangle(cornerRadius: Radius.m).strokeBorder(Color.textTertiary.opacity(0.4), lineWidth: Stroke.hairline) }
                .disabled(isSubmitting)
            if let error {
                Text(error).font(Font.callout).foregroundStyle(Color.danger).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if isSubmitting {
                    ProgressView().controlSize(.small)
                    Text("Creating worktree…").font(Font.caption).foregroundStyle(Color.textSecondary)
                }
                Button(isSubmitting ? "Stop" : "Cancel") {
                    if isSubmitting { submission?.cancel() } else { dismiss() }
                }
                .keyboardShortcut(.cancelAction)
                .frame(maxWidth: .infinity, alignment: .trailing)
                Button("Create Worktree and Start \(launch.title)") { submit() }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(!canStart)
            }
        }
        .padding(Spacing.xxl)
        .frame(width: Dimension.TaskSheet.width)
        .interactiveDismissDisabled(isSubmitting)
        .onAppear(perform: prepare)
        .task(id: projectID) { await loadBranches() }
    }

    private func prepare() {
        launch = settings.agentLaunch
        prompt = WorkItemPrompt.make(template: settings.prompts.startWork, item: item)
        let remembered = settings.tasks.lastProjects[item.projectMemoryKey]
        projectID = start.projectID ?? projects.first { $0.id == remembered }?.id ?? projects.first?.id
        branch = WorkItemBranch.proposal(for: item, existing: [])
    }

    private func loadBranches() async {
        guard let projectID else { return }
        let loaded = await store.availableBranches(projectID: projectID)
        guard !Task.isCancelled else { return }
        branches = loaded
        if !isBranchEdited { branch = WorkItemBranch.proposal(for: item, existing: existingNames) }
    }

    private func submit() {
        guard let projectID, canStart else { return }
        let launch = launch
        let name = trimmedBranch
        let remote = branches.first { $0.name == name }?.remote
        let text = prompt
        isSubmitting = true
        error = nil
        submission = Task {
            do {
                try await store.startWork(projectID: projectID, branch: name, remote: remote, launch: launch, prompt: text)
                settings.tasks.lastProjects[item.projectMemoryKey] = projectID
                settings.tasks.remember(itemID: item.id, projectID: projectID, branch: name)
                dismiss()
            }
            catch is CancellationError {
                let exists = store.projects.first { $0.id == projectID }?.worktrees.contains { $0.name == name } == true
                error = exists ? String(localized: "Creation was stopped too late: the worktree exists and is in the sidebar, but no agent was started.")
                               : String(localized: "Creation cancelled.")
            }
            catch { self.error = error.localizedDescription }
            isSubmitting = false
            submission = nil
        }
    }
}
#endif
