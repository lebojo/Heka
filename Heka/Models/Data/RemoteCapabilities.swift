import Foundation

struct RemoteCapabilities: OptionSet, Codable, Hashable, Sendable {
    let rawValue: Int

    static let gitActions = RemoteCapabilities(rawValue: 1 << 0)
    static let reviewReplies = RemoteCapabilities(rawValue: 1 << 1)
    static let replyDrafts = RemoteCapabilities(rawValue: 1 << 2)
    static let agentActions = RemoteCapabilities(rawValue: 1 << 3)
    static let agentChoices = RemoteCapabilities(rawValue: 1 << 4)

    static let hosted: RemoteCapabilities = [.gitActions, .reviewReplies, .replyDrafts, .agentActions, .agentChoices]

    static func advertised(isWritable: Bool) -> RemoteCapabilities {
        isWritable ? hosted : []
    }
}
