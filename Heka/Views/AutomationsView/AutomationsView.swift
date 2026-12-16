#if os(macOS)
import SwiftUI

struct AutomationsView: View {
    @Environment(AutomationEngine.self) private var engine
    @Environment(WorkspaceStore.self) private var workspace

    @State private var selection: UUID?
    @State private var editing: AutomationEditorSheet.Target?

    private var store: AutomationStore { engine.store }

    var body: some View {
        NavigationSplitView {
            List(store.automations, selection: $selection) { automation in
                AutomationRow(automation: automation)
            }
            .overlay {
                if store.automations.isEmpty {
                    ContentUnavailableView {
                        Label("No Automations", systemImage: "clock.badge.checkmark")
                    } description: {
                        Text("An automation sends a prompt to an agent on a schedule, or when something happens in a repository.")
                    } actions: {
                        Button("New Automation") { editing = .new }.disabled(store.isReadOnly)
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 240, ideal: 280)
            .toolbar {
                Button("New Automation", systemImage: "plus") { editing = .new }
                    .disabled(store.isReadOnly || workspace.projects.isEmpty)
                    .help(workspace.projects.isEmpty ? "Add a project first" : "New Automation")
            }
        } detail: {
            if let id = selection, let automation = store.automation(id) {
                AutomationDetail(editing: $editing, automation: automation)
            } else {
                ContentUnavailableView("Select an Automation", systemImage: "clock")
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { AutomationBanner() }
        .sheet(item: $editing) { target in AutomationEditorSheet(target: target) { selection = $0 } }
        .alert("Automation", isPresented: Binding(get: { engine.failure != nil }, set: { if !$0 { engine.failure = nil } })) {
            Button("OK") { engine.failure = nil }
        } message: {
            Text(engine.failure ?? "")
        }
        .navigationTitle("Automations")
        .frame(minWidth: 760, minHeight: 440)
    }

    static let windowID = "automations"
}
#endif
