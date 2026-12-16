import SwiftUI

struct NewEnvironmentSheet: View {
    let kind: NewEnvironmentKind

    var body: some View {
        switch kind {
        case .workspace: LocalWorkspaceEditor()
        case .container: EnvironmentEditor()
        case .ssh: SSHEnvironmentEditor()
        }
    }
}
