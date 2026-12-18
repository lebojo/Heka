#if os(macOS)
import SwiftUI

struct WorkspaceStripRow: View {
    @Environment(EnvironmentStore.self) private var environments

    @Binding var isCreating: Bool

    var body: some View {
        HStack(spacing: Spacing.xs) {
            ForEach(environments.summaries) { summary in
                WorkspaceStripItem(summary: summary)
            }
            Button("New Workspace…", systemImage: "plus") { isCreating = true }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .foregroundStyle(Color.textSecondary)
                .disabled(!environments.canCreateWorkspace)
                .help("New Workspace…")
        }
    }
}
#endif
