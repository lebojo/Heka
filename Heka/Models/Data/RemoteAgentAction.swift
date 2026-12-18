import Foundation

enum RemoteAgentAction: Codable, Equatable, Sendable {
    static let maximumBranchBytes = 256
    static let maximumAgentIDBytes = GenericAgent.maximumIDLength * 4

    case commit
    case changeRequest(baseBranch: String)
    case reviewFix(prompt: String, agent: String?)
}
