#if os(macOS)
import SwiftUI

struct BotEditorSheet: View {
    @Environment(BotEngine.self) private var engine
    @Environment(WorkspaceStore.self) private var workspace
    @Environment(SettingsStore.self) private var settings
    @Environment(\.dismiss) private var dismiss

    @State private var draft: Bot
    @State private var users: [BotConnectorKind: String] = [:]
    @State private var channels: [BotConnectorKind: String] = [:]
    @State private var typed: [String: String] = [:]
    @State private var stored: Set<String> = []
    @State private var showsIssue = false
    @State private var saveError: String?

    let target: Target
    let saved: (UUID) -> Void

    private var store: AutomationStore { engine.store }

    private var projects: [Project] { workspace.projects }

    private var issue: String? {
        showsIssue ? applied.issue(among: store.bots, projects: projects.map(\.id)) : nil
    }

    private var applied: Bot {
        var bot = draft
        for kind in BotConnectorKind.allCases {
            bot[kind].allow.users = BotAllowList.parse(users[kind] ?? "")
            bot[kind].allow.channels = BotAllowList.parse(channels[kind] ?? "")
        }
        return bot
    }

    private var usesNativeRuntime: Bool { settings.agentLaunch.usesNativeRuntime(for: draft.agent) }

    private var projectUsesEnvironment: Bool {
        projects.first { $0.id == draft.projectID }.map { $0.environment != HekaEnvironment.mainID } ?? false
    }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $draft.name)
                Picker("Project", selection: $draft.projectID) {
                    ForEach(projects) { project in Text(project.name).tag(project.id) }
                }
                Toggle("Create a new worktree for each request", isOn: $draft.usesWorktree)
                if let issue { ErrorMessage(text: issue) }
            }
            Section("Agent") {
                Picker("Agent", selection: $draft.agent) {
                    ForEach(ConversationAgent.allCases, id: \.self) { agent in Text(agent.title).tag(agent) }
                }
                if usesNativeRuntime {
                    TextField("Model (optional)", text: optional($draft.model))
                    TextField("Effort (optional)", text: optional($draft.effort))
                    TextField("Mode (optional)", text: optional($draft.mode))
                } else {
                    Text("Model, effort and mode apply when the native runtime is on for this agent (Settings → Agents). Without it the agent runs in a terminal: Heka can’t read its answer or take follow-up messages, and only tells the chat when it ends.")
                        .font(.caption).foregroundStyle(Color.textSecondary)
                }
                Toggle("Run without asking for permission", isOn: $draft.skipsPermissions)
                    .disabled(!settings.agentLaunch.skipsPermissions)
                if draft.skipsPermissions {
                    Label("Anyone on an allowed list can then make the agent run commands and change files on this Mac without being asked. Leave this off unless you trust every one of them and their account.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(Color.warning)
                }
                if !settings.agentLaunch.skipsPermissions {
                    Text("Turn on “skip permissions” in Settings → Agents to offer this option.")
                        .font(.caption).foregroundStyle(Color.textSecondary)
                }
                if projectUsesEnvironment {
                    Toggle("Start the environment if it’s stopped", isOn: $draft.startsEnvironment)
                }
            }
            Section("Safety") {
                Toggle("Allow approvals from chat", isOn: $draft.allowsApprovalsFromChat)
                if draft.allowsApprovalsFromChat {
                    Label("Anyone on the allowed list can then approve commands and file changes on this Mac by replying “yes”. Leave this off unless you trust every one of them and their account.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(Color.warning)
                }
                Stepper("Ignore requests older than \(draft.maximumAgeMinutes) minutes", value: $draft.maximumAgeMinutes, in: Bot.maximumAgeRange, step: 5)
                Text("A request that waited longer, for example while Heka was closed, is answered “missed while offline” instead of being run.")
                    .font(.caption).foregroundStyle(Color.textSecondary)
            }
            ForEach(BotConnectorKind.allCases, id: \.self) { kind in
                BotConnectorEditor(settings: Binding(get: { draft[kind] }, set: { draft[kind] = $0 }),
                                   users: usersText(kind), channels: channelsText(kind), typed: $typed, stored: $stored, kind: kind, bot: applied)
            }
            if let saveError {
                ErrorMessage(text: saveError)
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 560, minHeight: 640)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button("Cancel", role: .cancel) { cancel() }.keyboardShortcut(.cancelAction)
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
        _draft = State(initialValue: Bot(name: "", projectID: UUID()))
    }

    private func usersText(_ kind: BotConnectorKind) -> Binding<String> {
        Binding(get: { users[kind] ?? "" }, set: { users[kind] = $0 })
    }

    private func channelsText(_ kind: BotConnectorKind) -> Binding<String> {
        Binding(get: { channels[kind] ?? "" }, set: { channels[kind] = $0 })
    }

    private func optional(_ value: Binding<String?>) -> Binding<String> {
        Binding(get: { value.wrappedValue ?? "" }, set: { value.wrappedValue = $0.isEmpty ? nil : $0 })
    }

    private func load() {
        switch target {
        case .new:
            if let first = workspace.selectedContext?.project.id ?? projects.first?.id { draft.projectID = first }
        case .edit(let id):
            if let existing = store.bot(id) { draft = existing }
        }
        for kind in BotConnectorKind.allCases {
            users[kind] = draft[kind].allow.usersText
            channels[kind] = draft[kind].allow.channelsText
        }
        stored = engine.secrets.stored(BotSecret.accounts(of: draft.id) + [BotSecret.linearAccount])
    }

    private func cancel() {
        if case .new = target {
            for account in BotSecret.accounts(of: draft.id) { try? engine.secrets.delete(account) }
        }
        dismiss()
    }

    private func save() {
        showsIssue = true
        let bot = applied
        guard bot.issue(among: store.bots, projects: projects.map(\.id)) == nil else { return }
        do {
            try engine.secrets.saveTyped(&typed)
            let result: Bot
            switch target {
            case .new: result = try store.add(bot, projects: projects.map(\.id))
            case .edit: result = try store.update(bot, projects: projects.map(\.id))
            }
            try BotDisk.ensureFiles(of: result.id)
            engine.reconnect(result.id)
            saved(result.id)
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }
}
#endif
