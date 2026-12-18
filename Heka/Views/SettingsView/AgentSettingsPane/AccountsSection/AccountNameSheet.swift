#if os(macOS)
import SwiftUI

struct AccountNameSheet: View {
    @Environment(AgentAccountStore.self) private var accounts
    @Environment(WorkspaceStore.self) private var workspace
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var errorMessage: String?

    let agent: ConversationAgent

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            Text("Add a \(agent.title) Account").font(.sheetTitle)
            Text("Heka creates a private folder for this account and opens a terminal where you sign in. Your default account is not touched.")
                .font(.callout).foregroundStyle(Color.textSecondary).fixedSize(horizontal: false, vertical: true)
            TextField("Name", text: $name, prompt: Text("Work"))
                .onSubmit(create)
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Color.warning).textSelection(.enabled)
            }
            HStack {
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Create and Sign In…", action: create).keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || workspace.isReadOnly)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(Spacing.xxl)
        .frame(width: Dimension.Sheet.width)
    }

    private func create() {
        guard !workspace.isReadOnly else { return }
        do {
            let account = try accounts.create(name: name, for: agent)
            do {
                try workspace.signIn(account, using: accounts)
                dismiss()
            } catch {
                try? accounts.remove(account)
                errorMessage = error.localizedDescription
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
#endif
