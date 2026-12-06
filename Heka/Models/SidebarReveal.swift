import Foundation

struct SidebarReveal: Equatable, Sendable {
    let id = UUID()
    let blockID: UUID

    static func collapsedAncestors(of terminalID: UUID, in projects: [Project], folders: [ProjectFolder]) -> [UUID] {
        for project in projects {
            for worktree in project.worktrees where worktree.terminals.contains(where: { $0.id == terminalID }) {
                let folderIDs = project.folderID.map { [$0] + folders.ancestors(of: $0) } ?? []
                return [project.id, worktree.id] + [worktree.groupID].compactMap { $0 } + folderIDs
            }
        }
        return []
    }
}
