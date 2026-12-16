import SwiftUI

struct SessionApprovalAnswers: View {
    @Environment(SessionChat.self) private var chat

    @State private var answer = ""
    @State private var picked: Set<String> = []

    let approval: AgentApproval
    let isEnabled: Bool

    private var trimmedAnswer: String { answer.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var composedAnswer: String {
        guard approval.allowsSeveralChoices else { return trimmedAnswer }
        return AgentApproval.answer(picking: approval.choices.filter(picked.contains), adding: trimmedAnswer)
    }

    private var answerPrompt: LocalizedStringKey {
        approval.allowsSeveralChoices ? "Other answer" : "Your answer"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            ForEach(approval.choices, id: \.self) { choice in
                if approval.allowsSeveralChoices {
                    SessionApprovalChoiceToggle(isOn: isPicked(choice), title: choice, detail: approval.detail(of: choice),
                                                isExclusive: false)
                } else {
                    SessionApprovalChoice(approval: approval, choice: choice)
                }
            }
            if approval.allowsFreeform || approval.allowsSeveralChoices {
                HStack(spacing: Spacing.m) {
                    if approval.allowsFreeform {
                        TextField(answerPrompt, text: $answer, axis: .vertical)
                            .textFieldStyle(.roundedBorder)
                            .lineLimit(1...4)
                            .onSubmit(submit)
                    }
                    Button("Send Answer", action: submit)
                        .buttonStyle(.borderedProminent)
                        .disabled(composedAnswer.isEmpty)
                }
            }
        }
        .controlSize(.small)
        .disabled(!isEnabled || chat.isAnswering(approval))
    }

    private func isPicked(_ choice: String) -> Binding<Bool> {
        Binding {
            picked.contains(choice)
        } set: { isOn in
            if isOn { picked.insert(choice) } else { picked.remove(choice) }
        }
    }

    private func submit() {
        let text = composedAnswer
        guard !text.isEmpty else { return }
        Task {
            guard await chat.respond(to: approval, with: .answer(text)) else { return }
            answer = ""
            picked = []
        }
    }
}
