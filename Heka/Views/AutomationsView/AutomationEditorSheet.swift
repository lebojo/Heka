#if os(macOS)
import SwiftUI

struct AutomationEditorSheet: View {
    @Environment(AutomationEngine.self) private var engine
    @Environment(WorkspaceStore.self) private var workspace
    @Environment(SettingsStore.self) private var settings
    @Environment(InstalledAgents.self) private var installedAgents
    @Environment(AgentAccountStore.self) private var accounts
    @Environment(\.dismiss) private var dismiss

    @State private var draft: Automation
    @State private var showsIssues = false
    @State private var saveError: String?

    let target: Target
    let saved: (UUID) -> Void

    private var store: AutomationStore { engine.store }

    private var projects: [Project] { workspace.projects }

    private var issues: [AutomationField: String] {
        showsIssues ? draft.issues(among: store.automations, projects: projects.map(\.id)) : [:]
    }

    private var branchTemplate: Binding<String> {
        Binding(
            get: { if case .newWorktree(let template) = draft.workspace { template } else { AutomationWorkspace.defaultBranchTemplate } },
            set: { draft.workspace = .newWorktree(branchTemplate: $0) }
        )
    }

    private var usesWorktree: Binding<Bool> {
        Binding(
            get: { if case .newWorktree = draft.workspace { true } else { false } },
            set: { draft.workspace = $0 ? .newWorktree(branchTemplate: AutomationWorkspace.defaultBranchTemplate) : .mainFolder }
        )
    }

    private var usesNativeRuntime: Bool { draft.genericAgent == nil && settings.agentLaunch.usesNativeRuntime(for: draft.agent) }

    private var agentChoices: [AgentChoice] {
        var launch = AgentLaunch()
        launch.agent = draft.agent
        launch.generic = draft.genericAgent.flatMap { reference in
            installedAgents.generic.first { $0.id == reference.id } ?? AgentCatalog.definition(id: reference.id)
                ?? settings.customAgents.first { $0.id == reference.id }
        }
        var choices = launch.choices(among: ConversationAgent.allCases, generic: installedAgents.generic)
        if let reference = draft.genericAgent, !choices.contains(where: { $0.id == reference.id }) {
            choices.insert(AgentChoice(id: reference.id, title: reference.name), at: 0)
        }
        return choices
    }

    private var projectUsesEnvironment: Bool {
        projects.first { $0.id == draft.projectID }.map { $0.environment != HekaEnvironment.mainID } ?? false
    }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $draft.name)
                AutomationFieldIssue(text: issues[.name])
                Picker("Project", selection: $draft.projectID) {
                    ForEach(projects) { project in Text(project.name).tag(project.id) }
                }
                AutomationFieldIssue(text: issues[.project])
            }
            Section("When") {
                AutomationTriggerEditor(trigger: $draft.trigger)
                AutomationFieldIssue(text: issues[.trigger])
                if draft.trigger.isSchedule {
                    Toggle("Run once when Heka wakes up after missing a run", isOn: $draft.catchesUp)
                }
            }
            Section("Where") {
                Toggle("Create a new worktree for each run", isOn: usesWorktree)
                if usesWorktree.wrappedValue {
                    TextField("Branch", text: branchTemplate)
                    AutomationFieldIssue(text: issues[.branch])
                    Text("<name> becomes the automation’s name and <date> the date and time of the run.")
                        .font(.caption).foregroundStyle(Color.textSecondary)
                }
            }
            Section("Agent") {
                Picker("Agent", selection: Binding(get: { draft.choiceID }, set: { draft.choose($0, among: installedAgents.generic) })) {
                    ForEach(agentChoices) { choice in Text(choice.title).tag(choice.id) }
                }
                if draft.genericAgent != nil {
                    Text("This agent receives the prompt as a command argument. Model, effort and mode are not available for it.")
                        .font(.caption).foregroundStyle(Color.textSecondary)
                    Text("Heka can only read its terminal: the run counts as finished once the agent has been quiet for 20 seconds.")
                        .font(.caption).foregroundStyle(Color.textSecondary)
                } else if usesNativeRuntime {
                    TextField("Model (optional)", text: optional($draft.model))
                    TextField("Effort (optional)", text: optional($draft.effort))
                    TextField("Mode (optional)", text: optional($draft.mode))
                    AutomationFieldIssue(text: issues[.options])
                } else {
                    Text("Model, effort and mode apply when the native runtime is on for this agent (Settings → Agents).")
                        .font(.caption).foregroundStyle(Color.textSecondary)
                }
                if draft.genericAgent == nil, !accounts.accounts(for: draft.agent).isEmpty {
                    Text("Runs with the \(draft.agent.title) account that is active when the run starts: \(accounts.active(for: draft.agent)?.name ?? String(localized: "Default")) now. Accounts apply on This Mac only; change the active one in Settings → Agents → Accounts.")
                        .font(.caption).foregroundStyle(Color.textSecondary)
                }
                Toggle("Run without asking for permission", isOn: $draft.skipsPermissions)
                    .disabled(!settings.agentLaunch.skipsPermissions || draft.genericAgent != nil)
                if !settings.agentLaunch.skipsPermissions {
                    Text("Turn on “skip permissions” in Settings → Agents to offer this option.")
                        .font(.caption).foregroundStyle(Color.textSecondary)
                }
                if projectUsesEnvironment {
                    Toggle("Start the environment if it’s stopped", isOn: $draft.startsEnvironment)
                }
            }
            Section("Prompt") {
                TextEditor(text: $draft.prompt)
                    .font(.body)
                    .frame(minHeight: 120)
                AutomationFieldIssue(text: issues[.prompt])
            }
            if let saveError {
                ErrorMessage(text: saveError)
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 520, minHeight: 560)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }.keyboardShortcut(.defaultAction)
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .onAppear(perform: load)
    }

    enum Target: Identifiable {
        case new
        case edit(UUID)

        var id: String {
            switch self {
            case .new: "new"
            case .edit(let id): id.uuidString
            }
        }
    }

    init(target: Target, saved: @escaping (UUID) -> Void) {
        self.target = target
        self.saved = saved
        _draft = State(initialValue: Automation(name: "", projectID: UUID(), prompt: "", trigger: .daily(hour: 3, minute: 0)))
    }

    private func optional(_ value: Binding<String?>) -> Binding<String> {
        Binding(get: { value.wrappedValue ?? "" }, set: { value.wrappedValue = $0.isEmpty ? nil : $0 })
    }

    private func load() {
        switch target {
        case .new:
            if let first = workspace.selectedContext?.project.id ?? projects.first?.id { draft.projectID = first }
        case .edit(let id):
            if let existing = store.automation(id) { draft = existing }
        }
    }

    private func save() {
        showsIssues = true
        guard draft.issues(among: store.automations, projects: projects.map(\.id)).isEmpty else { return }
        do {
            let result: Automation
            switch target {
            case .new: result = try store.add(draft, projects: projects.map(\.id))
            case .edit: result = try store.update(draft, projects: projects.map(\.id))
            }
            saved(result.id)
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }
}
#endif
