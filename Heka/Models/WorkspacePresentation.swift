import Observation
import SwiftUI

@MainActor @Observable final class WorkspacePresentation {
    var sheet: WorkspaceSheet?
    var removal: Removal?
    var isCloningRepository = false
    var isJumping = false
    var coordinationTerminal: UUID?
}

extension FocusedValues {
    @Entry var workspacePresentation: WorkspacePresentation?
}
