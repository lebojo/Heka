import Foundation
import Observation

@MainActor @Observable final class SessionTranscript {
    private(set) var source: SessionChatSource = .terminal
    private(set) var messages: [SessionMessage] = []
    private(set) var options = AgentOptions()
    private(set) var turn: AgentTurn?
    @ObservationIgnored private var anchor = ""
    @ObservationIgnored private var anchorEnd = 0
    @ObservationIgnored private var latest = ""

    @discardableResult func sent(_ text: String) -> String? {
        guard source == .terminal else { return nil }
        anchor = String(latest.suffix(2_048))
        anchorEnd = latest.utf8.count
        let input = SessionMessage(kind: .input, text: text)
        messages.append(input)
        messages.append(SessionMessage(kind: .output, text: ""))
        messages.trimHistory(keepingAtLeast: 2)
        return input.id
    }

    func withdraw(_ inputID: String) {
        guard let index = messages.firstIndex(where: { $0.id == inputID }) else { return }
        messages.removeSubrange(index...)
    }

    func update(screen: String) {
        guard source == .terminal else { return }
        let text = String(decoding: screen.utf8.suffix(65_536), as: UTF8.self)
            .replacingOccurrences(of: "\0", with: "").trimmingCharacters(in: .newlines)
        guard latest != text else { return }
        latest = text
        let output: String
        if let start = outputStart(in: text) {
            output = String(text[start...]).trimmingCharacters(in: .newlines)
        } else {
            output = text
        }
        if messages.last?.kind == .output {
            messages[messages.count - 1].text = output
        } else {
            messages.append(SessionMessage(kind: .output, text: output))
        }
        messages.trimHistory(keepingAtLeast: 2)
    }

    private func outputStart(in text: String) -> String.Index? {
        guard !anchor.isEmpty else { return nil }
        let beforeSend = text.utf8.prefix(anchorEnd)
        return beforeSend.reversed().firstRange(of: anchor.utf8.reversed())?.lowerBound.base
    }

    var isNative: Bool { turn != nil }

    func useJournal(_ journal: ChatJournalRead, from source: SessionChatSource) {
        guard turn == nil else { return }
        if self.source != source { self.source = source }
        if messages != journal.messages { messages = journal.messages }
        let resolved = journal.options.resolved(defaults: journal.defaults)
        if options != resolved { options = resolved }
    }

    func useRuntime(_ source: SessionChatSource, messages: [SessionMessage], turn: AgentTurn, options: AgentOptions) {
        if self.source != source { self.source = source }
        if self.messages != messages { self.messages = messages }
        if self.turn != turn { self.turn = turn }
        if self.options != options { self.options = options }
    }

    func useTerminal() {
        guard source != .terminal || turn != nil else { return }
        source = .terminal
        turn = nil
        messages = []
        options = AgentOptions()
        anchor = ""
        anchorEnd = 0
        latest = ""
    }
}
