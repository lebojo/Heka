import SwiftUI

struct SessionTranscriptItems: View {
    let messages: [SessionMessage]
    let approvals: [AgentApproval]
    let agent: ConversationAgent?

    private var questionsAskedInCards: Set<String> {
        Set(approvals.compactMap { $0.kind == .question ? $0.toolCallID.map { "tool:\($0)" } : nil })
    }

    var body: some View {
        let hidden = questionsAskedInCards
        ForEach(SessionTranscriptItem.items(from: messages)) { item in
            if !hidden.contains(item.id) {
                SessionTranscriptRow(item: item, agent: agent)
            }
        }
    }
}
