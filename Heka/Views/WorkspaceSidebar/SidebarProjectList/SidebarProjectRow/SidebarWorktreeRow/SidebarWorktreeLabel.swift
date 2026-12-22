import SwiftUI

struct SidebarWorktreeLabel: View {
    @Environment(\.agentLaunch) private var agentLaunch
    @Environment(SidebarStore.self) private var store
    @Environment(WorkspacePresentation.self) private var presentation

    let projectID: UUID
    let worktreeGroups: [WorktreeGroup]
    let worktreeID: UUID
    let name: String
    let displayName: String
    let path: String
    let groupID: UUID?

    private var branch: GitBranch? { store.branch(at: path) }
    private var worktreeRemoval: Removal { .worktree(projectID: projectID, worktreeID: worktreeID, name: displayName) }

    #if os(macOS)
    private var worktreeTerminalID: UUID? {
        store.projects.first { $0.id == projectID }?.worktrees.first { $0.id == worktreeID }?.terminals.first?.id
    }
    #endif

    var body: some View {
        HStack(spacing: Spacing.s) {
            Image(systemName: "arrow.triangle.branch").foregroundStyle(Color.textSecondary)
            HStack(spacing: Spacing.s) {
                Text(displayName).lineLimit(1).layoutPriority(1)
                if let branch, branch.name != name {
                    SidebarBranchName(branch: branch, color: Color.textSecondary)
                }
            }
            .padding(.trailing, Spacing.m).frame(maxWidth: .infinity, alignment: .leading)
            Button { openTerminal() } label: { Image(systemName: "plus").font(Font.xs.weight(.semibold)) }
                .buttonStyle(.borderless).help("New terminal in \(displayName)")
                .accessibilityLabel("New terminal in \(displayName)")
        }
        .help(path)
        #if os(macOS)
        .draggable(worktreeID.uuidString, title: displayName, systemImage: "arrow.triangle.branch", color: Color.textSecondary)
        #endif
        .contextMenu {
            Button("New Terminal", systemImage: "terminal") { openTerminal() }
            #if os(macOS)
            OpenInNewWindowButton(title: "Open Worktree in New Window", terminalID: worktreeTerminalID)
            Button("Show in Finder", systemImage: "folder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path) }
            #endif
            Menu("Group", systemImage: "rectangle.stack") {
                Button("No Group") { store.moveWorktree(worktreeID, to: nil) }
                    .disabled(groupID == nil)
                ForEach(worktreeGroups) { group in
                    Button(group.name) { store.moveWorktree(worktreeID, to: group.id) }
                        .disabled(groupID == group.id)
                }
                Divider()
                Button("New Group…") { presentation.sheet = .worktreeGroup(projectID: projectID, worktreeID: worktreeID) }
            }
            Divider()
            RemovalButton(removal: worktreeRemoval, placement: .menu)
        }
        .swipeActions(edge: .trailing) {
            RemovalButton(removal: worktreeRemoval, placement: .swipe)
        }
    }

    private func openTerminal() { store.openTerminal(projectID: projectID, worktreeID: worktreeID, launch: agentLaunch) }
}
