import SwiftUI

struct OnboardingContainerActions: View {
    @Environment(EnvironmentStore.self) private var store
    @Environment(EnvironmentController.self) private var controller

    private let releasesURL = URL(string: EnvironmentSupport.releasesAddress)

    var body: some View {
        switch store.availability {
        case .cliMissing?, .cliTooOld?:
            OnboardingInstallLink(url: releasesURL)
        case .serviceStopped?:
            Button("Start") { Task { await controller.startService() } }
                .disabled(controller.serviceStart.isStarting)
        case .failed?:
            Button("Check Again") { Task { await controller.refreshAvailability() } }
        case .ready?, .unsupportedHardware?, .unsupportedOS?, nil:
            EmptyView()
        }
    }
}
