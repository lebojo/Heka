import SwiftUI

struct EnvironmentSettingsPane: View {
    @Environment(EnvironmentController.self) private var controller

    var body: some View {
        Form {
            EnvironmentRequirementsSection()
            EnvironmentListSection()
            SharedVolumeSection()
        }
        .formStyle(.grouped)
        .task { await controller.refreshAvailability() }
    }
}
