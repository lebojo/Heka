#if os(macOS)
import SwiftUI

struct TerminalAccountBadge: View {
    @Environment(AgentAccountStore.self) private var accounts

    let store: WorkspaceStore
    let terminalID: UUID

    private var account: (agent: ConversationAgent, name: String)? {
        guard let session = store.sessions.session(terminalID), !session.hasExited else { return nil }
        let running = session.native.map { ($0.agent, $0.accountDirectory) } ?? session.agent.map { ($0.agent, $0.accountDirectory) }
        guard let running, !accounts.accounts(for: running.0).isEmpty else { return nil }
        return (running.0, accounts.name(ofDirectory: running.1, for: running.0) ?? (running.1 == nil ? String(localized: "Default or set in the shell") : String(localized: "Unknown account")))
    }

    var body: some View {
        if let account {
            Label(account.name, systemImage: "person.crop.circle")
                .font(Font.xs).foregroundStyle(Color.textSecondary)
                .help("\(account.agent.title) was launched with the account “\(account.name)” and keeps it until it exits.")
        }
    }
}
#endif
