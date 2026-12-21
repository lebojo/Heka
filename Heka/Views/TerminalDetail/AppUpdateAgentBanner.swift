import SwiftUI

struct AppUpdateAgentBanner: View {
    @Environment(WorkspaceStore.self) private var store: WorkspaceStore?

    let session: TerminalSession

    private var updates: AppUpdateAgents { .shared }
    private var installed: String? { session.transcript.turn?.options?.version }
    private var agent: ConversationAgent? { session.hasExited ? nil : session.native?.agent }

    private var restartAdvice: LocalizedStringKey {
        agent == .claude ? "Restart the session to use the new version." : "Quit and reopen Heka to use the new version."
    }

    private var context: TerminalContext? {
        store?.context(for: session.terminalID).flatMap { $0.isFloating ? nil : $0 }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let agent, let context, let installed, let version = updates.availableVersion(of: agent, installed: installed) {
                HStack(spacing: Spacing.m) {
                    Label {
                        VStack(alignment: .leading) {
                            Text("\(agent.title) \(version) is available (you have \(installed))")
                            Text(restartAdvice).foregroundStyle(Color.textSecondary)
                        }
                    } icon: {
                        Image(systemName: "arrow.down.circle.fill").foregroundStyle(.tint)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Update") { update(agent, in: context) }
                        .buttonStyle(.bordered).buttonBorderShape(.capsule)
                        .help("Run “\(agent.updateCommand.joined(separator: " "))” in a new terminal")
                    Button { updates.dismiss(agent, version: version) } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless)
                        .help("Don’t remind me about this version")
                        .accessibilityLabel("Don’t remind me about this version")
                }
                .font(Font.caption)
                .controlSize(.small)
                .padding(.horizontal, Spacing.l).padding(.vertical, Spacing.s)
                .background(Material.bar)
                Divider()
            }
        }
        .task(id: agent) {
            guard let agent else { return }
            await updates.checkIfDue(agent)
        }
    }

    private func update(_ agent: ConversationAgent, in context: TerminalContext) {
        guard let store else { return }
        do {
            try store.addTerminal(projectID: context.project.id, worktreeID: context.worktree.id,
                                  name: String(localized: "Update \(agent.title)"), command: agent.updateCommand)
        } catch {
            store.errorMessage = error.localizedDescription
        }
    }
}
