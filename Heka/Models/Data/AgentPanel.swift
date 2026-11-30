import Foundation

struct AgentPanel: Codable, Equatable, Identifiable, Sendable {
    struct Section: Codable, Equatable, Identifiable, Sendable {
        let id: String
        var title: String?
        var footer: String?
        var items: [Item]
    }

    struct Item: Codable, Equatable, Identifiable, Sendable {
        enum State: String, Codable, Sendable {
            case on, off, selected, unselected, running, failed, disabled
        }

        let id: String
        var title: String
        var subtitle: String?
        var detail: String?
        var badges: [String] = []
        var state: State?
        var primaryAction: String?
        var actions: [Action] = []
    }

    struct Action: Codable, Equatable, Identifiable, Sendable {
        enum Role: String, Codable, Sendable {
            case normal, destructive
        }

        let id: String
        var title: String
        var symbol: String?
        var role: Role = .normal
        var input: Input?
        var confirmation: String?
    }

    struct Input: Codable, Equatable, Sendable {
        var title: String
        var placeholder: String = ""
        var initial: String = ""
        var isMultiline = false
    }

    let id: String
    var title: String
    var message: String?
    var isMonospaced = false
    var isSearchable = false
    var sections: [Section] = []
    var actions: [Action] = []
    var error: String?

    var hasControls: Bool {
        !actions.isEmpty || sections.contains { $0.items.contains { $0.primaryAction != nil || !$0.actions.isEmpty } }
    }

    init(id: String, title: String, message: String? = nil, isMonospaced: Bool = false, isSearchable: Bool = false,
         sections: [Section] = [], actions: [Action] = [], error: String? = nil) {
        self.id = id
        self.title = title
        self.message = message
        self.isMonospaced = isMonospaced
        self.isSearchable = isSearchable
        self.sections = sections
        self.actions = actions
        self.error = error
    }

    init(resultOf command: String, text: String) {
        self.init(id: command, title: "/" + command, message: text, isMonospaced: true)
    }
}

struct AgentPanelRequest: Codable, Equatable, Sendable {
    let panelID: String
    var itemID: String?
    let actionID: String
    var input: String?
}

enum AgentPanelOutcome: Equatable, Sendable {
    case panel(AgentPanel)
    case close(notice: String?)
    case prompt(String)
}
