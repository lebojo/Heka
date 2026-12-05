import SwiftUI

struct EnvironmentRequirementsSection: View {
    @Environment(EnvironmentStore.self) private var store

    var body: some View {
        Section("Requirements") {
            switch store.availability {
            case nil:
                LabeledContent("Container Tool") {
                    ProgressView().controlSize(.small)
                }
            case .ready?:
                Label("Environments are ready.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Color.success)
            case .some(let availability) where !availability.isFeatureVisible:
                Text(availability.message)
                    .fixedSize(horizontal: false, vertical: true)
            case .some(let availability):
                Text(availability.message)
                    .fixedSize(horizontal: false, vertical: true)
                EnvironmentRequirementActions(availability: availability)
            }
        }
    }
}
