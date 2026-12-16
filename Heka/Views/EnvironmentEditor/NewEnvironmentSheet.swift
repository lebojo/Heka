import SwiftUI

struct NewEnvironmentSheet: View {
    let kind: NewEnvironmentKind

    var body: some View {
        switch kind {
        case .container: EnvironmentEditor()
        case .ssh: SSHEnvironmentEditor()
        }
    }
}
