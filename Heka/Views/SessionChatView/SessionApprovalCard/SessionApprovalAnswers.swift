import SwiftUI

struct SessionApprovalAnswers: View {
    @Environment(SessionChat.self) private var chat

    @State private var answer = ""

    let approval: AgentApproval
    let isEnabled: Bool

    private var trimmedAnswer: String { answer.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            ForEach(approval.choices, id: \.self) { choice in
                SessionApprovalButton(approval: approval, response: .answer(choice), title: choice, role: nil, isPrimary: false)
            }
            if approval.allowsFreeform {
                HStack(spacing: Spacing.m) {
                    TextField("Your answer", text: $answer, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1...4)
                        .onSubmit(submit)
                    Button("Send Answer", action: submit)
                        .buttonStyle(.borderedProminent)
                        .disabled(trimmedAnswer.isEmpty)
                }
            }
        }
        .controlSize(.small)
        .disabled(!isEnabled || chat.isAnswering(approval))
    }

    private func submit() {
        let text = trimmedAnswer
        guard !text.isEmpty else { return }
        Task {
            if await chat.respond(to: approval, with: .answer(text)) { answer = "" }
        }
    }
}
