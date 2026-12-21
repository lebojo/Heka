import SwiftUI

struct NewEnvironmentSheet: View {
    @Environment(EnvironmentStore.self) private var environments

    let kind: NewEnvironmentKind

    var body: some View {
        switch kind {
        case .workspace: WorkspaceEditSheet(environmentID: environments.activeWorkspace.environmentID)
        case .container: EnvironmentEditor()
        }
    }
}
