import AppKit

@MainActor enum DictationFocus {
    static func target(composer: UUID?, composerWindow: UUID?, window: UUID) -> DictationTarget? {
        if let terminal = NSApp.keyWindow?.firstResponder as? SharedProcessTerminalView, let session = terminal.receiver as? TerminalSession {
            return .terminal(session.terminalID)
        }
        guard composerWindow == window else { return nil }
        return composer.map(DictationTarget.composer)
    }
}

extension ChatDrafts: DictationComposerOutput {
    func appendDictation(_ text: String, to terminal: UUID) {
        var draft = self[terminal: terminal]
        draft.text = DictationInsertion.inserting(text, into: draft.text, at: nil, joiner: DictationSettings(defaults: .standard).joiner).text
        self[terminal: terminal] = draft
    }
}

extension TerminalSessions: DictationTerminalOutput {
    func typeDictation(_ text: String, into terminal: UUID) async throws {
        guard let session = session(terminal), !session.hasExited else {
            throw WorkspaceError(message: String(localized: "The terminal is closed or its process has ended."))
        }
        try await session.type(text, submitting: false, from: .local)
    }
}
