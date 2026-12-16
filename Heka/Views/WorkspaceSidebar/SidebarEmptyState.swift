#if os(macOS)
import SwiftUI

struct SidebarEmptyState: View {
    @Environment(WorkspaceStore.self) private var store
    @Environment(EnvironmentStore.self) private var environments
    @Environment(FloatingTerminalStore.self) private var floating

    let result: SidebarFilterResult
    let query: String

    private var isEmpty: Bool {
        store.visibleProjects.isEmpty && store.visibleFolders.isEmpty && store.visibleOrphanWorktrees.isEmpty
    }
    private var hasNoResults: Bool {
        !query.isEmpty && result.groups.isEmpty && result.ungrouped.isEmpty
            && !store.visibleOrphanWorktrees.contains { $0.folderName.localizedStandardContains(query) || ($0.branch?.localizedStandardContains(query) ?? false) }
    }

    var body: some View {
        if isEmpty, environments.environment(store.activeEnvironmentID)?.isSSH == true {
            VStack(spacing: Spacing.m) {
                Image(systemName: "server.rack").font(Font.emptyStateSymbol)
                Text("Terminals on this SSH host").font(Font.m.weight(.medium))
                Text("Projects, Git and files on an SSH host aren’t supported yet. Open a floating terminal to work on the host.")
                    .font(Font.s).multilineTextAlignment(.center)
                Button("Open Floating Terminal") { floating.isPresented = true }
                    .controlSize(.small).padding(.top, Spacing.xs)
            }
            .foregroundStyle(Color.textSecondary)
            .padding()
        } else if isEmpty {
            VStack(spacing: Spacing.m) {
                Image(systemName: "folder.badge.plus").font(Font.emptyStateSymbol)
                Text("All your projects in one place").font(Font.m.weight(.medium))
                Text("Add a project to get started.").font(Font.s).foregroundStyle(Color.textSecondary)
                if environments.environment(store.activeEnvironmentID)?.isLocal == true, store.projects.contains(where: { $0.workspace == HekaEnvironment.mainID }) {
                    Text("Projects missing? An older version of Heka may have moved them to This Mac. Use Move to Workspace on a project there.")
                        .font(Font.s).multilineTextAlignment(.center)
                }
                Button("Add Project…") { store.chooseProjects() }
                    .controlSize(.small).padding(.top, Spacing.xs)
                    .disabled(!store.canImport)
            }
            .foregroundStyle(Color.textSecondary)
            .padding()
        } else if hasNoResults {
            Text("No Results").font(Font.callout).foregroundStyle(Color.textSecondary)
        }
    }
}
#endif
