import Foundation

enum JumpTarget: Hashable, Sendable {
    case environment(UUID)
    case folder(UUID)
    case project(UUID)
    case worktreeGroup(projectID: UUID, groupID: UUID)
    case worktree(projectID: UUID, worktreeID: UUID)
    case terminal(UUID)
    case pane(UUID)
    case command(ShortcutAction)
    case settings(SettingsTab)
    case toggleInspector
    case showTasks
    case showCoordination
}
