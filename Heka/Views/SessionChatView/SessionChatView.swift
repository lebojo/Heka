import SwiftUI

struct SessionChatView: View {
    @AppStorage(ChatTheme.storageKey) private var theme = ChatTheme.system

    @Environment(\.colorScheme) private var colorScheme

    @State private var chat: SessionChat

    let messages: [SessionMessage]
    let source: SessionChatSource
    let options: AgentOptions
    let commands: [SlashCommand]
    let isEnabled: Bool
    let status: AgentStatus?
    let turn: AgentTurn?
    let canRespond: Bool
    let prompt: TerminalPrompt?

    private var activity: ChatActivity {
        ChatActivity(status: status, isSending: chat.isSending || chat.awaitsAgent, isEnabled: isEnabled)
    }

    private var isAgentWorking: Bool {
        source.agent != nil && activity.showsIndicator
    }

    private var presentedPanel: AgentPanel? { chat.presented(turn?.panel) }

    private var isPanelPresented: Binding<Bool> {
        Binding { presentedPanel != nil } set: { isPresented in
            if !isPresented, let panel = presentedPanel { chat.closePanel(panel.id) }
        }
    }

    private var unconfirmedCandidates: [UUID] {
        isAgentWorking ? [] : chat.sendingPendingIDs
    }

    var body: some View {
        SessionTranscriptList(messages: messages, pending: chat.pendingMessages, approvals: turn?.approvals ?? [], source: source,
                              isNative: turn != nil, canRespond: isEnabled && canRespond, showsTypingIndicator: isAgentWorking)
        .background(.background)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                if let prompt, turn == nil {
                    SessionTerminalPromptCard(prompt: prompt, isEnabled: isEnabled && canRespond)
                        .frame(maxWidth: Dimension.Chat.readableWidth)
                        .padding([.horizontal, .top], Spacing.xl)
                        .frame(maxWidth: .infinity)
                        .background(.background)
                }
                SessionComposer(source: source, options: options, nativeOptions: turn?.options, commands: commands, isEnabled: isEnabled, isNative: turn != nil,
                                isBusy: !(status?.acceptsCommands ?? true), isWorking: isAgentWorking,
                                isInterruptible: activity.allowsInterrupt(from: source, status: status))
            }
        }
        .backgroundStyle(theme.surface)
        .environment(\.colorScheme, theme.colorScheme(following: colorScheme))
        .environment(chat)
        .sheet(isPresented: isPanelPresented) {
            if let presentedPanel {
                SessionPanelSheet(panel: presentedPanel)
                    .id(presentedPanel.id)
                    .environment(chat)
            }
        }
        .onChange(of: turn?.panel?.id) { _, id in
            chat.awaitsAgent = false
            if id == nil { chat.panelClosed() }
        }
        .onChange(of: status) { chat.awaitsAgent = false }
        .onChange(of: messages, initial: true) { chat.reconcilePending(with: messages) }
        .task(id: unconfirmedCandidates) {
            let candidates = unconfirmedCandidates
            guard !candidates.isEmpty else { return }
            try? await Task.sleep(for: PendingChatMessages.confirmationGrace)
            guard !Task.isCancelled else { return }
            chat.markPendingUnconfirmed(candidates)
        }
        .task(id: chat.awaitsAgent) {
            guard chat.awaitsAgent else { return }
            try? await Task.sleep(for: ChatActivity.agentStartGrace)
            chat.awaitsAgent = false
        }
        .alert("Couldn’t Send", isPresented: $chat.error.isPresent) {
            Button("OK") { chat.error = nil }
        } message: { Text(chat.error ?? "") }
    }

    init(channel: any SessionChannel, messages: [SessionMessage], source: SessionChatSource, options: AgentOptions,
         commands: [SlashCommand], isEnabled: Bool, status: AgentStatus?, turn: AgentTurn? = nil, canRespond: Bool = true,
         prompt: TerminalPrompt? = nil) {
        _chat = State(initialValue: SessionChat(channel: channel))
        self.messages = messages
        self.source = source
        self.options = options
        self.commands = commands
        self.isEnabled = isEnabled
        self.status = status
        self.turn = turn
        self.canRespond = canRespond
        self.prompt = prompt
    }
}
