import Foundation

struct ReviewFixDraft: Equatable, Sendable {
    var prompt: String
    var agent: ConversationAgent
    let count: Int

    init(threads: [ReviewThread], template: String, agent: ConversationAgent) {
        prompt = ReviewPrompt.fix(threads, template: template)
        self.agent = agent
        count = threads.count
    }
}
