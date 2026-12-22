#if os(macOS)
import SwiftUI

struct SidebarEmptyState: View {
    @Environment(WorkspaceStore.self) private var store
    @Environment(EnvironmentStore.self) private var environments

    let workspaceID: UUID
    let result: SidebarFilterResult
    let query: String

    private var workspace: HekaWorkspace { environments.workspace(workspaceID) ?? .main }
    private var orphans: [DiscoveredWorktree] { store.orphans(store.orphanWorktrees, in: workspaceID) }
    private var isEmpty: Bool {
        !store.projects.contains { $0.workspace == workspaceID } && !store.folders.contains { $0.workspace == workspaceID } && orphans.isEmpty
    }
    private var hasNoResults: Bool {
        !query.isEmpty && result.groups.isEmpty && result.ungrouped.isEmpty
            && !orphans.contains { $0.folderName.localizedStandardContains(query) || ($0.branch?.localizedStandardContains(query) ?? false) }
    }

    var body: some View {
        if isEmpty {
            VStack(spacing: Spacing.m) {
                Image(systemName: "folder.badge.plus").font(Font.emptyStateSymbol)
                Text("All your projects in one place").font(Font.m.weight(.medium))
                Text("Add a project to get started.").font(Font.s).foregroundStyle(Color.textSecondary)
                if workspace.environmentID == HekaEnvironment.mainID, !workspace.isDefault, store.projects.contains(where: { $0.workspace == HekaEnvironment.mainID }) {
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
