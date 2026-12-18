#if os(macOS)
import SwiftUI

struct UsageAccountSwitcher: View {
    @Environment(AgentAccountStore.self) private var accounts
    @Environment(WorkspaceStore.self) private var workspace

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
        if !accounts.accounts(for: agent).isEmpty {
            Picker("Account", selection: activeID) {
                Text("Default").tag(UUID?.none)
                ForEach(accounts.accounts(for: agent)) { account in
                    Text(account.name).tag(UUID?.some(account.id))
                }
            }
            .pickerStyle(.menu)
            .fixedSize()
            .help("Account used the next time Heka launches \(agent.title). Running sessions keep their account.")
        }
    }
}
#endif
