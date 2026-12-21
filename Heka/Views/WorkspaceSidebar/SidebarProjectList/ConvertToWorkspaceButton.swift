#if os(macOS)
import SwiftUI

struct ConvertToWorkspaceButton: View {
    @Environment(\.undoManager) private var undoManager
    @Environment(WorkspaceStore.self) private var store
    @Environment(EnvironmentStore.self) private var environments
    @Environment(WorkspaceSlide.self) private var slide
    @Environment(FloatingTerminalStore.self) private var floating

    let folder: ProjectFolder

    var body: some View {
        if folder.sourcePath == nil {
            Button("Convert to Workspace", systemImage: "square.stack.3d.up") {
                store.convertFolderToWorkspace(folder.id, environments: environments, slide: slide, floating: floating, undoManager: undoManager)
            }
            .disabled(!environments.canCreateWorkspace || store.isReadOnly)
        }
    }
}
#endif
