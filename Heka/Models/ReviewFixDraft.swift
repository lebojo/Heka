import Foundation

struct ReviewFixDraft: Equatable, Sendable {
    enum Kind: Sendable {
        case comments, notes, checks
    }

    enum Destination: Hashable, Sendable {
        case newTerminal, runningAgent
    }

    var prompt: String
    var launch: AgentLaunch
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

    init(threads: [ReviewThread], template: String, launch: AgentLaunch) {
        prompt = ReviewPrompt.fix(threads, template: template)
        self.launch = launch
        count = threads.count
    }

    init(prompt: String, launch: AgentLaunch, count: Int) {
        self.prompt = prompt
        self.launch = launch
        self.count = count
    }

    init(notes: [DiffNote], template: String, launch: AgentLaunch, destination: Destination) {
        prompt = ReviewPrompt.notes(notes, template: template)
        self.launch = launch
        count = notes.count
        kind = .notes
        self.destination = destination
    }

    init(checks: [FailedCheck], launch: AgentLaunch) {
        prompt = ""
        self.launch = launch
        count = checks.count
        kind = .checks
        isPreparing = true
    }
}
