import Foundation

enum BotConnectorKind: String, Codable, CaseIterable, Hashable, Sendable {
    case telegram, slack, github, linear

    var title: String {
        switch self {
        case .telegram: "Telegram"
        case .slack: "Slack"
        case .github: "GitHub"
        case .linear: "Linear"
        }
    }

    var usesTrigger: Bool { self == .github || self == .linear }
}

struct BotAllowList: Codable, Equatable, Sendable {
    var users: [String] = []
    var channels: [String] = []
}

struct BotConnectorSettings: Codable, Equatable, Sendable {
    static let defaultTrigger = "@heka"

    var isEnabled = false
    var allow = BotAllowList()
    var trigger = BotConnectorSettings.defaultTrigger
}

struct BotProgress: Codable, Equatable, Sendable {
    static let seenLimit = 200

    var cursors: [String: String] = [:]
    var seen: [String] = []
}

struct Bot: Codable, Identifiable, Equatable, Sendable {
    static let maximumAgeRange = 1...1440

    var id = UUID()
    var name: String
    var isEnabled = true
    var projectID: UUID
    var usesWorktree = true
    var agent = ConversationAgent.claude
    var model: String?
    var effort: String?
    var mode: String?
    var allowsApprovalsFromChat = false
    var skipsPermissions = false
    var startsEnvironment = false
    var maximumAgeMinutes = 30
    var telegram = BotConnectorSettings()
    var slack = BotConnectorSettings()
    var github = BotConnectorSettings()
    var linear = BotConnectorSettings()
    var createdAt = Date.now
    var progress = BotProgress()

    subscript(kind: BotConnectorKind) -> BotConnectorSettings {
        get {
            switch kind {
            case .telegram: telegram
            case .slack: slack
            case .github: github
            case .linear: linear
            }
        }
        set {
            switch kind {
            case .telegram: telegram = newValue
            case .slack: slack = newValue
            case .github: github = newValue
            case .linear: linear = newValue
            }
        }
    }

    var enabledConnectors: [BotConnectorKind] {
        BotConnectorKind.allCases.filter { self[$0].isEnabled }
    }

    var automation: Automation {
        Automation(id: id, name: name, isEnabled: isEnabled, projectID: projectID, agent: agent, model: model, effort: effort, mode: mode,
                   prompt: "", trigger: .daily(hour: 0, minute: 0), skipsPermissions: skipsPermissions, startsEnvironment: startsEnvironment)
    }

    var folderName: String { id.uuidString }
}
