import SwiftUI

struct SidebarProjectLabel: View {
    @Environment(SidebarStore.self) private var store
    @Environment(WorkspacePresentation.self) private var presentation

    let project: Project

    private var isIdle: Bool { project.worktrees.allSatisfy { $0.terminals.isEmpty } }
    private var primaryBranch: GitBranch? {
        project.worktrees.first(where: \.isPrimary).flatMap { store.branch(at: $0.path) }
    }

    var body: some View {
        HStack(spacing: Spacing.s) {
            Image(systemName: project.appearance.displaySymbol.systemName).foregroundStyle(project.appearance.color)
            HStack(spacing: Spacing.xs) {
                Text(project.name).lineLimit(1).layoutPriority(1)
                if isIdle {
                    Image(systemName: "moon").font(Font.caption)
                }
                if let primaryBranch {
                    SidebarBranchName(branch: primaryBranch, color: Color.textSecondary)
                }
            }
            .foregroundStyle(isIdle ? Color.textSecondary : Color.textPrimary)
            .contentShape(Rectangle())
            .onTapGesture { activate() }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { activate() }
            .help(isIdle ? String(localized: "Idle project — click to open a terminal") : project.name)
            .padding(.trailing, Spacing.m).frame(maxWidth: .infinity, alignment: .leading)
            if store.busyProjects.contains(project.id) { ProgressView().controlSize(.mini) }
            else {
                Button { presentation.sheet = .worktree(project.id, project.name) } label: { Image(systemName: "plus").font(Font.s.weight(.semibold)) }
                    .buttonStyle(.borderless).help("Create a worktree for \(project.name)")
                    .accessibilityLabel("Create a worktree for \(project.name)")
            }
        }
        .contentShape(Rectangle())
        .help(project.path)
        #if os(macOS)
        .draggable(store.beginDraggingProject(project.id), title: project.name, systemImage: project.appearance.displaySymbol.systemName,
                   color: project.appearance.color)
        #endif
        .contextMenu { SidebarProjectMenu(project: project) }
        .swipeActions(edge: .trailing) {
            RemovalButton(removal: .project(project.id), placement: .swipe)
        }
    }

    private func activate() {
        if isIdle { store.wakeProject(project.id) }
        else { store.setExpanded(project.id, !store.isExpanded(project.id)) }
    }
}
