import SwiftUI

struct EnvironmentSettingsPane: View {
    @Environment(EnvironmentStore.self) private var store
    @Environment(EnvironmentController.self) private var controller

    var body: some View {
        Form {
            EnvironmentRequirementsSection()
            if store.availability?.isFeatureVisible == true {
                EnvironmentListSection()
                SharedVolumeSection()
            }
        }
        .formStyle(.grouped)
        .task { await controller.refreshAvailability() }
    }
}
