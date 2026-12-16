import Foundation

struct RunningAgent: Hashable, Sendable {
    let terminalID: UUID
    let terminalName: String
    let agent: ConversationAgent?
    let isNative: Bool
    let isBusy: Bool

    var title: String { agent?.title ?? String(localized: "the agent") }
}
