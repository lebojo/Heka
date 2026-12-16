import SwiftUI

struct DropDestination: Sendable {
    let worktree: String
    let pathMap: EnvironmentPathMap
}

extension EnvironmentValues {
    @Entry var dropDestination: DropDestination?
}
