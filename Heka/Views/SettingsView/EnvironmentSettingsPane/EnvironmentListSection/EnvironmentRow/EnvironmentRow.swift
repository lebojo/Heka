import SwiftUI

struct EnvironmentRow: View {
    @Environment(EnvironmentStore.self) private var store
    @Environment(EnvironmentController.self) private var controller

    let environment: HekaEnvironment

    private var image: String { environment.ssh?.displayName ?? environment.container?.image ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(spacing: Spacing.m) {
                Image(systemName: environment.displaySymbol.systemName)
                    .font(Font.xl)
                    .foregroundStyle(environment.tint?.color ?? Color.textSecondary)
                    .frame(width: IconSize.l)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(environment.name)
                    Text(image)
                        .font(.caption).foregroundStyle(Color.textSecondary)
                        .lineLimit(1).truncationMode(.middle)
                        .help(image)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if controller.needsRestart(environment.id) {
                    Text("Restart to apply")
                        .font(.caption).foregroundStyle(Color.warning)
                        .help("Shared volumes or settings changed. Restarting the environment applies them and stops its terminals.")
                }
                EnvironmentStateLabel(state: store.state(of: environment.id), isRemote: environment.isSSH)
                EnvironmentRowActions(environment: environment)
            }
            if let operation = controller.operations[environment.id] {
                EnvironmentOperationStatus(environmentID: environment.id, operation: operation)
            }
            if environment.isSSH {
                SSHConnectionStatusView(environmentID: environment.id)
            }
        }
    }
}
