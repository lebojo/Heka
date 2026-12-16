import Foundation

struct EnvironmentDeletionReport: Equatable, Sendable {
    enum SignIn: String, CaseIterable, Identifiable, Sendable {
        case claude, codex, gitHub, copilot

        var id: Self { self }

        var title: String {
            switch self {
            case .claude: "Claude"
            case .codex: "Codex"
            case .gitHub: "GitHub CLI"
            case .copilot: "Copilot"
            }
        }
    }

    var homeSize: Int64 = 0
    var conversationCount = 0
    var hasOpenCodeConversations = false
    var signIns: [SignIn] = []
    var tools: [String] = []
    var projects: [String] = []
    var sharedVolumes: [String] = []
    var remoteSessions: [String] = []
    var remoteSessionsError: String?

    var hasConversations: Bool { conversationCount > 0 || hasOpenCodeConversations }

    var projectList: String { Self.list(projects) }
    var signInList: String { Self.list(signIns.map(\.title)) }
    var toolList: String { Self.list(tools) }
    var sharedVolumeList: String { Self.list(sharedVolumes) }

    var conversationSummary: String {
        guard hasOpenCodeConversations else { return conversationCount.formatted() }
        return String(localized: "\(conversationCount) and OpenCode’s history")
    }

    private static func list(_ names: [String]) -> String {
        names.isEmpty ? String(localized: "None") : names.formatted(.list(type: .and))
    }
}
