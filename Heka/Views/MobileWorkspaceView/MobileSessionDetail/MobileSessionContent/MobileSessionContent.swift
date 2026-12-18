import SwiftUI

struct MobileSessionContent: View {
    @State private var isLaunching = false

    let mode: SessionDisplayMode
    let context: TerminalContext
    let session: MobileTerminalSession
    let store: MobileWorkspaceStore

    var body: some View {
        if session.isChat {
            SessionChatView(channel: MobileSessionChannel(store: store, terminalID: context.terminal.id),
                            messages: session.messages, source: session.chatSource, options: session.agentOptions,
                            commands: session.turn.map { session.chatSource.nativeSlashCommands(reported: $0.options) } ?? session.chatSource.slashCommands,
                            isEnabled: store.isConnected && !session.hasExited,
                            status: store.terminalSummary(context.terminal.id)?.status,
                            turn: session.turn, canRespond: !session.isReadOnly, prompt: session.terminalPrompt)
            .id(context.terminal.id)
        } else {
            MobileTerminalViewport(session: session)
                .id(session.identity)
                .disabled(!store.isConnected || session.hasExited)
            if mode == .chat, store.isConnected, !session.hasExited, !store.installedAgents.isEmpty {
                AgentShortcutBar(agents: store.installedAgents.map(TerminalAgent.integrated), resumable: []) { agent, _ in
                    guard let agent = agent.integrated else { return }
                    isLaunching = true
                    Task {
                        await store.launch(agent, in: context)
                        isLaunching = false
                    }
                }
                .disabled(isLaunching)
            }
        }
        if session.hasExited {
            SessionExitLabel(code: session.exitCode).font(Font.caption).padding(Spacing.s)
        }
    }
}
