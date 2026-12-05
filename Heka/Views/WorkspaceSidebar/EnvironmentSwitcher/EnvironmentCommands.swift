#if os(macOS)
import SwiftUI

struct EnvironmentCommands: Commands {
    let environments: EnvironmentStore

    var body: some Commands {
        CommandGroup(after: .sidebar) {
            if !environments.environments.isEmpty {
                Divider()
                ForEach(Array(environments.allEnvironments.prefix(ShortcutAction.environmentSelections.count).enumerated()), id: \.element.id) { index, environment in
                    Button("Switch to \(environment.name)") { environments.activeEnvironmentID = environment.id }
                        .keyboardShortcut(ShortcutAction.environmentSelections[index])
                }
            }
        }
    }
}
#endif
