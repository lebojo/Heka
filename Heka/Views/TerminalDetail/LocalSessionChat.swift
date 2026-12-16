import SwiftUI

struct LocalSessionChat: View {
    @State private var commands: [SlashCommand] = []
    @State private var apps: McpAppHost

    let session: TerminalSession

    private var commandScope: String {
        [session.transcript.source.rawValue, session.path, session.agent?.configDirectory?.path ?? ""].joined(separator: "\u{0}")
    }

    private var shownCommands: [SlashCommand] {
        guard let turn = session.transcript.turn else { return commands }
        return session.transcript.source.nativeSlashCommands(reported: turn.options)
    }

    var body: some View {
        SessionChatView(channel: session, messages: session.transcript.messages, source: session.transcript.source,
                        options: session.transcript.options, commands: shownCommands, isEnabled: !session.hasExited,
                        status: session.agentStatus, turn: session.transcript.turn, prompt: session.terminalPrompt)
        .environment(apps)
        .onDisappear { apps.closeAll() }
        .id(session.identity)
        .task(id: session.identity) {
            session.acquireChat()
            await Task.waitUntilCancelled()
            session.releaseChat()
        }
        .task(id: commandScope) {
            let source = session.transcript.source
            commands = source.slashCommands
            let discovered = await SlashCommandDiscovery.commands(for: source, directory: session.path,
                                                                 configDirectory: session.agent?.configDirectory,
                                                                 home: AgentHomes.for(environmentID: session.environmentID).home)
            guard !Task.isCancelled else { return }
            commands = discovered
        }
    }

    init(session: TerminalSession) {
        self.session = session
        _apps = State(initialValue: McpAppHost { [weak session] in session?.native?.runtime as? any McpAppRuntime })
    }
}
