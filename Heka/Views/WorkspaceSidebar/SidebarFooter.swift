import SwiftUI

struct SidebarFooter: View {
    @Environment(WorkspaceStore.self) private var store
    @Environment(EnvironmentStore.self) private var environments

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            if !environments.environments.isEmpty { WorkspaceStrip() }
            HStack(spacing: Spacing.s) {
                Image(systemName: "terminal")
                Text(store.isImporting ? "Importing repositories…" : "\(store.terminalCount) terminals")
                    .padding(.trailing, Spacing.m + Spacing.s).frame(maxWidth: .infinity, alignment: .leading)
                if store.isImporting { ProgressView().controlSize(.mini) }
                else { Text("\(store.sessions.runningWorkspaceCount) open") }
            }
            .font(Font.s).foregroundStyle(Color.textSecondary)
            .padding(.horizontal, Spacing.l).padding(.vertical, Spacing.l)
        }
    }
}
