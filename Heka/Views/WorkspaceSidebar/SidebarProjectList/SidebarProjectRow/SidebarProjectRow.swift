import SwiftUI

struct SidebarProjectRow: View {
    @Environment(\.agentLaunch) private var agentLaunch
    @Environment(\.previewedCollapsed) private var previewedCollapsed
    @Environment(SidebarStore.self) private var store

    let project: Project
    let query: String
    let showAll: Bool

    private var isExpanded: Binding<Bool> {
        query.isEmpty ? Bindable(store)[expanded: project.id, previewing: previewedCollapsed] : .constant(true)
    }

    var body: some View {
        let content = SidebarProjectInput(project: project, query: query, showAll: showAll).content()
        DisclosureGroup(isExpanded: isExpanded) {
            ForEach(content.primary) { worktree in
                SidebarTerminalList(worktreeID: worktree.id, query: content.showsEverything ? "" : query)
                if worktree.terminals.isEmpty {
                    Button("Open Terminal") { store.openTerminal(projectID: project.id, worktreeID: worktree.id, launch: agentLaunch) }
                        .buttonStyle(.plain).font(Font.caption).foregroundStyle(Color.textSecondary)
                }
            }
            ForEach(content.groups) { group in
                SidebarWorktreeGroupRow(project: project, content: group, query: query)
            }
            #if os(macOS)
            .onMove(perform: store.isReadOnly ? nil : { store.reorderWorktreeGroups(in: project.id, content.groups.map(\.id), from: $0, to: $1) })
            #endif
            ForEach(content.ungrouped) { worktree in
                SidebarWorktreeRow(projectID: project.id, worktreeGroups: project.worktreeGroups, worktree: worktree, query: query, showAll: content.showsEverything)
            }
            #if os(macOS)
            .onMove(perform: store.isReadOnly ? nil : { store.reorderWorktrees(in: project.id, content.ungrouped.map(\.id), from: $0, to: $1) })
            #endif
        } label: {
            SidebarProjectLabel(project: project)
        }
    }
}
