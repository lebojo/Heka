#if os(macOS)
import SwiftUI

struct AccountsSection: View {
    @Environment(AgentAccountStore.self) private var accounts

    var body: some View {
        Section {
            ForEach(ConversationAgent.allCases) { agent in
                AccountAgentGroup(agent: agent)
            }
            if let notice = accounts.loadNotice {
                Label(notice, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Color.warning).textSelection(.enabled)
            }
        } header: {
            Text("Accounts")
        } footer: {
            Text("Applies to agents launched by Heka: new terminals, inspector actions, the native runtime, resuming and “heka agent create”. Running sessions keep their account, and an agent typed by hand in a shell uses whatever that shell has. Accounts are for This Mac: agents in containers use their own home.")
                .font(.caption).foregroundStyle(Color.textSecondary)
        }
    }
}
#endif
