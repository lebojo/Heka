#if os(macOS)
import SwiftUI

struct WorkspaceDeletionSheet: View {
    let environment: HekaEnvironment

    var body: some View {
        if environment.isLocal {
            LocalWorkspaceDeletionSheet(environment: environment)
        } else {
            EnvironmentDeletionSheet(environment: environment)
        }
    }
}
#endif
