import SwiftUI

struct EnvironmentRequirementsSection: View {
    @Environment(EnvironmentStore.self) private var store

    var body: some View {
        Section("Requirements") {
            Label("SSH hosts only need the ssh tool that comes with macOS, so they work on every Mac.", systemImage: "checkmark.circle.fill")
                .foregroundStyle(Color.success)
            switch store.availability {
            case _ where !store.isContainerVisible:
                Text("Linux containers need a Mac with Apple silicon and macOS 26 or later, so they aren’t offered on this Mac.")
                    .fixedSize(horizontal: false, vertical: true)
            case nil:
                LabeledContent("Container Tool") {
                    ProgressView().controlSize(.small)
                }
            case .ready?:
                Label("Environments are ready.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Color.success)
            case .some(let availability):
                Text(availability.message)
                    .fixedSize(horizontal: false, vertical: true)
                EnvironmentRequirementActions(availability: availability)
            }
        }
    }
}
