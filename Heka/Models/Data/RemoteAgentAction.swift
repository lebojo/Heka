import Foundation

enum RemoteAgentAction: Codable, Equatable, Sendable {
    static let maximumThreads = 200
    static let maximumBranchBytes = 256

    case commit
    case changeRequest(baseBranch: String)
    case reviewFix(threads: [String], agent: ConversationAgent?)
}
