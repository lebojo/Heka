#if os(macOS)
import SwiftUI

struct EnvironmentCommands: Commands {
    let environments: EnvironmentStore
    let slide: WorkspaceSlide

    var body: some Commands {
        CommandGroup(after: .sidebar) {
            if !environments.environments.isEmpty {
                Divider()
                ForEach(Array(environments.allEnvironments.prefix(ShortcutAction.environmentSelections.count).enumerated()), id: \.element.id) { index, environment in
                    Button("Switch to \(environment.name)") { slide.go(to: environment.id, in: environments) }
                        .keyboardShortcut(ShortcutAction.environmentSelections[index])
                }
            }
        }
    }
}
#endif
