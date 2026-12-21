#if os(macOS)
import SwiftUI

struct WorkspacePeek: View {
    @Environment(WorkspaceStore.self) private var store
    @Environment(EnvironmentStore.self) private var environments

    let workspaceID: UUID
    let page: SidebarPage

    private var workspace: HekaWorkspace { environments.workspace(workspaceID) ?? .main }

    var body: some View {
        let rows = SidebarFilterInput(folders: store.folders, projects: store.projects, query: "", environmentID: workspaceID).filtered().peekRows
        VStack(spacing: 0) {
            HStack {
                if page == .projects {
                    EnvironmentSwitcherLabel(workspace: workspace, showsEnvironment: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text(page.title).font(Font.headline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    EnvironmentSwitcherLabel(workspace: workspace, showsEnvironment: false)
                }
            }
            .frame(minHeight: IconSize.l)
            .padding(.horizontal, Spacing.l).padding(.top, Spacing.m)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Spacing.s) {
                    ForEach(rows) { row in
                        Label(row.name, systemImage: row.appearance.displaySymbol.systemName)
                            .foregroundStyle(row.appearance.color)
                            .lineLimit(1)
                            .padding(.leading, CGFloat(row.depth) * Spacing.l)
                    }
                }
                .padding(Spacing.l)
            }
            .scrollDisabled(true)
            .overlay {
                if rows.isEmpty {
                    Text("No projects yet").font(Font.callout).foregroundStyle(Color.textSecondary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}
#endif
