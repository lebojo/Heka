import SwiftUI

struct EnvironmentSettingsPane: View {
    @Environment(EnvironmentController.self) private var controller
    @Environment(EnvironmentStore.self) private var store

    var body: some View {
        Form {
            LocalWorkspaceSection()
            if store.showsContainers {
                EnvironmentRequirementsSection()
                EnvironmentListSection()
                SharedVolumeSection()
            }
            SSHHostSection()
        }
        .formStyle(.grouped)
        .task { await controller.refreshAvailability() }
    }
}
