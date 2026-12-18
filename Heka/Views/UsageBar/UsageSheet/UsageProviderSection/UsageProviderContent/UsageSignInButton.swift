import SwiftUI

struct UsageSignInButton: View {
    @Environment(WorkspaceStore.self) private var workspace
    @Environment(UsageStore.self) private var usage
    @Environment(AgentAccountStore.self) private var accounts
    @Environment(\.dismiss) private var dismiss

    let provider: UsageProvider

    var body: some View {
        if usage.pendingSignIns.contains(provider) {
            HStack(spacing: Spacing.s) {
                ProgressView().controlSize(.small)
                Text("Waiting for sign-in…").font(.callout).foregroundStyle(Color.textSecondary)
            }
        } else {
            Button("Sign In…", action: signIn)
                .disabled(workspace.isReadOnly)
                .help("Opens a Heka terminal that runs “\(provider.signInCommand.joined(separator: " "))”")
        }
    }

    private func signIn() {
        do {
            if let account = accounts.active(for: provider.agent) {
                try workspace.signIn(account, using: accounts)
            } else {
                try workspace.addTerminalInCurrentContext(name: String(localized: "\(provider.title) Sign-In"), command: provider.signInCommand)
            }
            usage.watchSignIn(provider)
            dismiss()
        } catch {
            workspace.errorMessage = error.localizedDescription
        }
    }
}
