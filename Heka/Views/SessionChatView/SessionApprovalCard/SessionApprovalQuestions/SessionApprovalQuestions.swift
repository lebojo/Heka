import SwiftUI

struct SessionApprovalQuestions: View {
    @Environment(SessionChat.self) private var chat

    @State private var picks: [String: Set<String>] = [:]
    @State private var customAnswers: [String: String] = [:]

    let approval: AgentApproval
    let questions: [AgentApproval]
    let isEnabled: Bool

    private var answerLines: [String] {
        questions.map { question in
            AgentApproval.line(picking: question.choices.filter { picks[question.id, default: []].contains($0) },
                               adding: customAnswers[question.id, default: ""])
        }
    }

    private var isComplete: Bool { !answerLines.contains(where: \.isEmpty) }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            ForEach(questions) { question in
                SessionApprovalQuestionField(picks: picksBinding(for: question), customAnswer: customAnswerBinding(for: question),
                                             question: question)
            }
            Button("Send Answers", action: submit)
                .buttonStyle(.borderedProminent)
                .disabled(!isComplete)
        }
        .controlSize(.small)
        .disabled(!isEnabled || chat.isAnswering(approval))
    }

    private func picksBinding(for question: AgentApproval) -> Binding<Set<String>> {
        Binding { picks[question.id, default: []] } set: { picks[question.id] = $0 }
    }

    private func customAnswerBinding(for question: AgentApproval) -> Binding<String> {
        Binding { customAnswers[question.id, default: ""] } set: { customAnswers[question.id] = $0 }
    }

    private func submit() {
        guard isComplete else { return }
        let text = answerLines.joined(separator: "\n")
        Task {
            guard await chat.respond(to: approval, with: .answer(text)) else { return }
            picks = [:]
            customAnswers = [:]
        }
    }
}
