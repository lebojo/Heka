#if os(macOS)
import SwiftUI

struct BotDetail: View {
    @Environment(BotEngine.self) private var engine
    @Environment(WorkspaceStore.self) private var workspace
    @Environment(\.openDocument) private var openDocument

    @State private var isConfirmingDeletion = false
    @State private var fileError: String?

    @Binding var editing: BotEditorSheet.Target?

    let bot: Bot

    private var runs: [AutomationRun] { engine.store.history(of: bot.id).reversed() }

    private var ignoredMentions: [BotEngine.Ignored] { engine.ignored.filter { $0.botID == bot.id } }

    private var project: String {
        workspace.projects.first { $0.id == bot.projectID }?.name ?? String(localized: "Removed project")
    }

    var body: some View {
        List {
            Section {
                LabeledContent("Project", value: project)
                LabeledContent("Agent", value: bot.agent.title)
                LabeledContent("Where", value: bot.usesWorktree ? String(localized: "A new worktree for each request") : String(localized: "Main folder"))
                LabeledContent("Approvals from chat", value: bot.allowsApprovalsFromChat ? String(localized: "Allowed") : String(localized: "Only in Heka"))
                LabeledContent("Ignores requests older than", value: String(localized: "\(bot.maximumAgeMinutes) minutes"))
            }
            Section("Connectors") {
                if bot.enabledConnectors.isEmpty {
                    Text("No connector is on. Edit the bot to connect Telegram, Slack, GitHub or Linear.").foregroundStyle(Color.textSecondary)
                }
                ForEach(bot.enabledConnectors, id: \.self) { kind in BotStatusRow(bot: bot, kind: kind) }
            }
            if !ignoredMentions.isEmpty {
                Section("Ignored mentions") {
                    ForEach(ignoredMentions) { entry in
                        LabeledContent {
                            Button("Allow") { engine.allow(entry) }.disabled(engine.store.isReadOnly)
                        } label: {
                            Text("\(entry.senderName) on \(entry.kind.title) is not in the allowed list. Allow them to accept their requests.")
                        }
                    }
                }
            }
            Section("Soul and Memory") {
                Button("Open SOUL.md", systemImage: "doc.text") { open(BotDisk.soulURL(of: bot.id)) }
                Button("Open MEMORY.md", systemImage: "brain") { open(BotDisk.memoryURL(of: bot.id)) }
                if let fileError {
                    ErrorMessage(text: fileError)
                }
            }
            Section("History") {
                if runs.isEmpty {
                    Text("No request yet. Send the bot a message from a connector.").foregroundStyle(Color.textSecondary)
                }
                ForEach(runs) { run in AutomationRunRow(run: run) }
            }
        }
        .navigationTitle(bot.name)
        .toolbar {
            Button("Edit", systemImage: "pencil") { editing = .edit(bot.id) }.disabled(engine.store.isReadOnly)
            Button("Delete", systemImage: "trash") { isConfirmingDeletion = true }.disabled(engine.store.isReadOnly)
        }
        .confirmationDialog("Delete “\(bot.name)”?", isPresented: $isConfirmingDeletion) {
            Button("Delete", role: .destructive) { delete() }
        } message: {
            Text("The bot, its history, SOUL.md, MEMORY.md and its tokens are deleted. Worktrees and terminals it created stay.")
        }
    }

    private func open(_ url: URL) {
        Task {
            do {
                try BotDisk.ensureFiles(of: bot.id)
                try await openDocument(at: url)
                fileError = nil
            } catch {
                fileError = String(localized: "Couldn’t open \(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
    }

    private func delete() {
        let id = bot.id
        engine.remove(id)
        guard engine.store.bot(id) == nil else { return }
        BotDisk.remove(id)
        for account in BotSecret.accounts(of: id) {
            do { try engine.secrets.delete(account) } catch { engine.failure = error.localizedDescription }
        }
    }
}
#endif
