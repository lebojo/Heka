#if os(macOS)
import SwiftUI

struct WorkspaceEditSheet: View {
    let environment: HekaEnvironment

    var body: some View {
        if environment.isLocal {
            LocalWorkspaceEditor(environment: environment)
        } else if environment.isSSH {
            SSHEnvironmentEditor(editing: environment)
        } else {
            EnvironmentEditSheet(environment: environment)
        }
    }
}
#endif
