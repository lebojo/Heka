#if os(macOS)
import SwiftUI

struct AccountAgentGroup: View {
    @Environment(AgentAccountStore.self) private var accounts
    @Environment(WorkspaceStore.self) private var workspace

    @State private var isNaming = false

    let agent: ConversationAgent

    private var activeID: Binding<UUID?> {
        Binding(
            get: { accounts.active(for: agent)?.id },
            set: { id in
                do { try accounts.setActive(accounts.accounts(for: agent).first { $0.id == id }, for: agent) }
                catch { workspace.errorMessage = error.localizedDescription }
            }
        )
    }

    var body: some View {
        if let reason = agent.accountsUnavailableReason {
            LabeledContent(agent.title) {
                VStack(alignment: .trailing, spacing: Spacing.xs) {
                    Text("One account").foregroundStyle(Color.textSecondary)
                    Text(reason).font(.caption).foregroundStyle(Color.textSecondary).multilineTextAlignment(.trailing)
                }
            }
        } else {
            Picker(agent.title, selection: activeID) {
                Text("Default").tag(UUID?.none)
                ForEach(accounts.accounts(for: agent)) { account in
                    Text(account.name).tag(UUID?.some(account.id))
                }
            }
            .help("The account used the next time Heka launches \(agent.title). Running sessions keep their account.")
            ForEach(accounts.accounts(for: agent)) { account in
                AccountRow(account: account)
            }
            Button("Add \(agent.title) Account…") { isNaming = true }
                .disabled(workspace.isReadOnly)
                .sheet(isPresented: $isNaming) { AccountNameSheet(agent: agent) }
        }
    }
}
#endif
