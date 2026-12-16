import SwiftUI

struct SSHConnectionStatusView: View {
    @Environment(EnvironmentController.self) private var controller

    let environmentID: UUID

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            switch controller.ssh.status(of: environmentID) {
            case .connecting:
                HStack(spacing: Spacing.m) {
                    ProgressView().controlSize(.small)
                    Text("Connecting…").foregroundStyle(Color.textSecondary)
                    Button("Stop") { controller.cancelOperation(environmentID) }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            case .failed(let failure):
                ErrorMessage(text: failure.localizedDescription)
            case .untrusted(let challenge):
                SSHHostKeyPrompt(environmentID: environmentID, challenge: challenge)
            case .connected(let facts):
                ForEach(facts.warnings, id: \.self) { warning in
                    Label(warning, systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(Color.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
            case .disconnected(let reason?):
                Label(reason, systemImage: "bolt.horizontal.slash")
                    .font(.caption).foregroundStyle(Color.warning)
                    .fixedSize(horizontal: false, vertical: true)
            case .disconnected(nil):
                EmptyView()
            }
            if let notice = controller.ssh.notices[environmentID] {
                HStack(alignment: .top) {
                    Label(notice, systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(Color.warning)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Dismiss") { controller.ssh.clearNotice(environmentID) }
                }
            }
        }
    }
}
