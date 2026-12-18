#if os(macOS)
import SwiftUI

struct AccountRow: View {
    @Environment(AgentAccountStore.self) private var accounts
    @Environment(WorkspaceStore.self) private var workspace

    @State private var isSignedIn: Bool?
    @State private var isConfirmingRemoval = false

    let account: AgentAccount

    private var signIn: AgentAccountStore.SignIn? { accounts.signIns[account.id] }

    var body: some View {
        LabeledContent {
            HStack(spacing: Spacing.m) {
                AccountStatus(signIn: signIn, isSignedIn: isSignedIn)
                Button("Sign In…", action: openSignIn).disabled(workspace.isReadOnly || signIn == .waiting)
                Button("Remove…", role: .destructive) { isConfirmingRemoval = true }
            }
        } label: {
            Text(account.name)
            Text(account.directory.abbreviatingHome).font(.captionMono).textSelection(.enabled)
        }
        .padding(.leading, Spacing.l)
        .task(id: signIn) { isSignedIn = await AgentAccountCredentials.isSignedIn(account) }
        .confirmationDialog("Remove “\(account.name)”?", isPresented: $isConfirmingRemoval) {
            Button("Move Folder to Trash", role: .destructive, action: remove)
        } message: {
            Text("Heka moves the folder it created for this account to the Trash: \(account.directory.abbreviatingHome). It holds the \(account.agent.title) sign-in and the conversations of this account. Your other accounts are not touched. Heka refuses while a terminal uses it.")
        }
    }

    private func openSignIn() {
        do { try workspace.signIn(account, using: accounts) }
        catch { workspace.errorMessage = error.localizedDescription }
    }

    private func remove() {
        do { try accounts.remove(account) }
        catch { workspace.errorMessage = error.localizedDescription }
    }
}
#endif
