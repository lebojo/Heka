import SwiftUI

struct SessionMessageRow: View, Equatable {
    let message: SessionMessage
    let agent: ConversationAgent?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch message.presentation {
            case .input:
                SessionInputMessage(text: message.text)
            case .assistant:
                VStack(alignment: .leading, spacing: Spacing.m) {
                    SessionAgentHeader(agent: agent)
                    SessionMarkdown(text: message.text, style: .body)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            case .reasoning:
                SessionMarkdown(text: message.text, style: .reasoning)
            case .commandResult:
                SessionCommandResultMessage(message: message)
            case .tool:
                SessionToolMessage(message: message)
            case .notice:
                SessionNoticeMessage(text: message.text)
            case .question(let questions):
                SessionQuestionMessage(message: message, questions: questions)
            case .output:
                SessionOutputMessage(title: String(localized: "Session Output"), text: message.text)
            }
        }
        .quotable(message, agent: agent)
    }
}
