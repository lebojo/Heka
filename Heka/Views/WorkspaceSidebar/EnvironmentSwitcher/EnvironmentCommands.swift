#if os(macOS)
import SwiftUI

struct EnvironmentCommands: Commands {
    let environments: EnvironmentStore
    let slide: WorkspaceSlide

    var body: some Commands {
        CommandGroup(after: .sidebar) {
            if environments.workspaces.count > 1 {
                Divider()
                ForEach(Array(environments.workspaces.prefix(ShortcutAction.environmentSelections.count).enumerated()), id: \.element.id) { index, workspace in
                    Button("Switch to \(workspace.name)") { slide.go(to: workspace.id, in: environments) }
                        .keyboardShortcut(ShortcutAction.environmentSelections[index])
                }
            }
        }
    }
}
#endif
