import SwiftUI

struct EnvironmentRequirementActions: View {
    @Environment(EnvironmentController.self) private var controller

    let availability: EnvironmentAvailability

    private let releasesURL = URL(string: EnvironmentSupport.releasesAddress)!

    private var offersDownload: Bool {
        switch availability {
        case .cliMissing, .cliTooOld: true
        case .unsupportedHardware, .unsupportedOS, .serviceStopped, .failed, .ready: false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(spacing: Spacing.s) {
                if controller.serviceStart.isStarting {
                    ProgressView().controlSize(.small)
                }
                if offersDownload {
                    Link("Open Releases Page", destination: releasesURL)
                }
                if availability == .serviceStopped {
                    Button("Start Container Service") { Task { await controller.startService() } }
                }
                Button("Check Again") { Task { await controller.refreshAvailability() } }
            }
            .disabled(controller.serviceStart.isStarting)
            .frame(maxWidth: .infinity, alignment: .trailing)
            if let failure = controller.serviceStart.failure {
                Text(failure)
                    .font(.callout).foregroundStyle(Color.danger)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Text("The first start can ask to install a Linux kernel. Run “container system start” in Terminal to answer, then check again.")
                    .font(.caption).foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
