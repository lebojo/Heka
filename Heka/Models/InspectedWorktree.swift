import Foundation

struct InspectedWorktree: Hashable, Sendable {
    let projectID: UUID
    let worktreeID: UUID
}
