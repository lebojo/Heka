import SwiftUI

struct EnvironmentOperationStatus: View {
    @Environment(EnvironmentController.self) private var controller

    let environmentID: UUID
    let operation: EnvironmentOperation

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            EnvironmentOperationProgress(operation: operation)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !operation.isActive {
                Button("Dismiss") { controller.clearError(environmentID) }
            } else if operation.phase.isCancellable {
                Button("Cancel") { controller.cancelOperation(environmentID) }
            }
        }
    }
}
