import SwiftUI

struct NewEnvironmentSheet: View {
    let kind: NewEnvironmentKind

    var body: some View {
        switch kind {
        case .workspace: WorkspaceEditSheet()
        case .container: EnvironmentEditor()
        }
    }
}
