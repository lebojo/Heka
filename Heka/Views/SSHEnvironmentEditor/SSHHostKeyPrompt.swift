import SwiftUI

struct SSHHostKeyPrompt: View {
    @Environment(EnvironmentController.self) private var controller

    @State private var isTrusting = false
    @State private var error: String?

    let environmentID: UUID
    let challenge: SSHHostKeyChallenge

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Label("Check the host’s fingerprint", systemImage: "key")
                .font(Font.label)
            Text("Heka has never connected to \(challenge.host). Compare these fingerprints with the ones your host’s administrator or provider published. Trusting adds them to \(challenge.knownHostsPath.abbreviatingHome).")
                .font(.caption).foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(challenge.keys, id: \.line) { key in
                LabeledContent(key.type) {
                    Text(key.fingerprint).font(Font.captionMono).textSelection(.enabled)
                }
                .font(.caption)
            }
            if let error {
                ErrorMessage(text: error)
            }
            Button("Trust This Host and Connect") { trust() }
                .disabled(isTrusting)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private func trust() {
        isTrusting = true
        error = nil
        Task {
            do {
                try controller.ssh.trustHostKey(of: environmentID)
                try await controller.start(environmentID)
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
            isTrusting = false
        }
    }
}
