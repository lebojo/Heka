#if os(macOS)
import SwiftUI

struct WorkspaceStrip: View {
    @Environment(EnvironmentStore.self) private var environments

    @State private var isCreating = false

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
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.horizontal, Spacing.l).padding(.top, Spacing.m)
        .sheet(isPresented: $isCreating) { LocalWorkspaceEditor() }
    }
}
#endif
