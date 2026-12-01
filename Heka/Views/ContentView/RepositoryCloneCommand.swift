import SwiftUI

struct RepositoryCloneCommand: Commands {
    @FocusedValue(\.workspacePresentation) private var presentation

    let isDisabled: Bool

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Clone Git Repository…") { presentation?.isCloningRepository = true }
                .disabled(isDisabled || presentation == nil)
        }
    }
}
