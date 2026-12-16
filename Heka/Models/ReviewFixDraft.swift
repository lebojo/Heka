import Foundation

struct ReviewFixDraft: Equatable, Sendable {
    enum Kind: Sendable {
        case comments, notes, checks
    }

    enum Destination: Hashable, Sendable {
        case newTerminal, runningAgent
    }

    var prompt: String
    var agent: ConversationAgent
    let count: Int
    var kind = Kind.comments
    var destination = Destination.newTerminal
    var isPreparing = false
    var notices: [String] = []

    var terminalName: String {
        switch kind {
        case .comments: String(localized: "Review Fixes")
        case .notes: String(localized: "Diff Notes")
        case .checks: String(localized: "Check Fixes")
        }
    }

    init(threads: [ReviewThread], template: String, agent: ConversationAgent) {
        prompt = ReviewPrompt.fix(threads, template: template)
        self.agent = agent
        count = threads.count
    }

    init(notes: [DiffNote], template: String, agent: ConversationAgent, destination: Destination) {
        prompt = ReviewPrompt.notes(notes, template: template)
        self.agent = agent
        count = notes.count
        kind = .notes
        self.destination = destination
    }

    init(checks: [FailedCheck], agent: ConversationAgent) {
        prompt = ""
        self.agent = agent
        count = checks.count
        kind = .checks
        isPreparing = true
    }
}
