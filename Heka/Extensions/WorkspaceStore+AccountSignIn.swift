import Foundation

extension WorkspaceStore {
    func signIn(_ account: AgentAccount, using accounts: AgentAccountStore) throws {
        guard activeEnvironmentID == HekaEnvironment.mainID else {
            throw WorkspaceError(message: String(localized: "Accounts are for This Mac. Switch to This Mac, then sign in."))
        }
        let command = UsageProvider(account.agent).signInCommand
        try addTerminalInCurrentContext(name: String(localized: "\(account.agent.title) Sign-In · \(account.name)"),
                                        command: account.agent.command(command, inAccount: account.directory))
        accounts.watchSignIn(account)
    }
}
