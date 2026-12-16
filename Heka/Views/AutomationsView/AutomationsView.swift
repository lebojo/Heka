#if os(macOS)
import SwiftUI

struct AutomationsView: View {
    @Environment(AutomationEngine.self) private var engine
    @Environment(BotEngine.self) private var bots
    @Environment(WorkspaceStore.self) private var workspace

    @State private var selection: Selection?
    @State private var editing: AutomationEditorSheet.Target?
    @State private var editingBot: BotEditorSheet.Target?

    private var store: AutomationStore { engine.store }

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section("Automations") {
                    ForEach(store.automations) { automation in
                        AutomationRow(automation: automation).tag(Selection.automation(automation.id))
                    }
                }
                Section("Bots") {
                    ForEach(store.bots) { bot in
                        BotRow(bot: bot).tag(Selection.bot(bot.id))
                    }
                    Label("Needs You", systemImage: "bell.badge")
                        .badge(bots.needsYou.count)
                        .tag(Selection.needsYou)
                }
            }
            .overlay {
                if store.automations.isEmpty && store.bots.isEmpty {
                    ContentUnavailableView {
                        Label("No Automations", systemImage: "clock.badge.checkmark")
                    } description: {
                        Text("An automation sends a prompt to an agent on a schedule, or when something happens in a repository. A bot answers requests sent from Telegram, Slack, GitHub or Linear.")
                    } actions: {
                        Button("New Automation") { editing = .new }.disabled(store.isReadOnly)
                        Button("New Bot") { editingBot = .new }.disabled(store.isReadOnly)
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 240, ideal: 280)
            .toolbar {
                Menu("New", systemImage: "plus") {
                    Button("New Automation") { editing = .new }
                    Button("New Bot") { editingBot = .new }
                }
                .disabled(store.isReadOnly || workspace.projects.isEmpty)
                .help(workspace.projects.isEmpty ? "Add a project first" : "New Automation or Bot")
            }
        } detail: {
            if case .automation(let id)? = selection, let automation = store.automation(id) {
                AutomationDetail(editing: $editing, automation: automation)
            } else if case .bot(let id)? = selection, let bot = store.bot(id) {
                BotDetail(editing: $editingBot, bot: bot)
            } else if selection == .needsYou {
                BotNeedsYouList()
            } else {
                ContentUnavailableView("Select an Automation or a Bot", systemImage: "clock")
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { AutomationBanner() }
        .sheet(item: $editing) { target in AutomationEditorSheet(target: target) { selection = .automation($0) } }
        .sheet(item: $editingBot) { target in BotEditorSheet(target: target) { selection = .bot($0) } }
        .alert("Automation", isPresented: Binding(get: { engine.failure != nil }, set: { if !$0 { engine.failure = nil } })) {
            Button("OK") { engine.failure = nil }
        } message: {
            Text(engine.failure ?? "")
        }
        .alert("Bot", isPresented: Binding(get: { bots.failure != nil }, set: { if !$0 { bots.failure = nil } })) {
            Button("OK") { bots.failure = nil }
        } message: {
            Text(bots.failure ?? "")
        }
        .navigationTitle("Automations")
        .frame(minWidth: 760, minHeight: 440)
    }

    enum Selection: Hashable {
        case automation(UUID)
        case bot(UUID)
        case needsYou
    }

    static let windowID = "automations"
}
#endif
