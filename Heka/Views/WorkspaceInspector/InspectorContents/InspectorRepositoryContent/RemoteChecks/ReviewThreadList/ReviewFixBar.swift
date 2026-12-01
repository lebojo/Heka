#if os(macOS)
import SwiftUI

struct ReviewFixBar: View {
    @Environment(SettingsStore.self) private var settings

    @State private var isPresented = false

    @Binding var selection: Set<String>

    let threads: [ReviewThread]
    let source: any InspectorSource

    private var selected: [ReviewThread] {
        threads.filter { selection.contains($0.id) }
    }

    private var isAllSelected: Bool {
        threads.allSatisfy { selection.contains($0.id) }
    }

    var body: some View {
        HStack(spacing: Spacing.s) {
            Button(isAllSelected ? "Deselect All" : "Select All", action: toggleAll)
            Spacer(minLength: Spacing.xs)
            Button("Fix with \(settings.agentLaunch.agent.title)…", systemImage: "wand.and.sparkles") { isPresented = true }
                .disabled(selected.isEmpty)
                .help("Select comments with their checkbox or ⌘-click, then send them to an agent")
        }
        .controlSize(.small)
        .sheet(isPresented: $isPresented) {
            ReviewFixSheet(selection: $selection, threads: selected, template: settings.prompts.reviewFix, agent: settings.agentLaunch.agent,
                           source: source)
        }
    }

    private func toggleAll() {
        selection = isAllSelected ? [] : Set(threads.map(\.id))
    }
}
#endif
