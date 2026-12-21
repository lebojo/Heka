import SwiftUI

struct EnvironmentSettingsPane: View {
    @Environment(EnvironmentController.self) private var controller
    @Environment(EnvironmentStore.self) private var store

    var body: some View {
        Form {
            WorkspaceSection()
            if store.showsContainers {
                EnvironmentRequirementsSection()
                EnvironmentListSection()
                SharedVolumeSection()
            }
        }
        .formStyle(.grouped)
        .task { await controller.refreshAvailability() }
    }
}
