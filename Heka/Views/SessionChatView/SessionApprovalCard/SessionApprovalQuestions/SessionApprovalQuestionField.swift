import SwiftUI

struct SessionApprovalQuestionField: View {
    @Binding var picks: Set<String>
    @Binding var customAnswer: String

    let question: AgentApproval

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            if let heading = question.detail {
                Text(verbatim: heading).font(Font.caption).foregroundStyle(Color.textSecondary)
            }
            Text(verbatim: question.title).font(Font.chatChoice).textSelection(.enabled)
            ForEach(question.choices, id: \.self) { choice in
                SessionApprovalChoiceToggle(isOn: isPicked(choice), title: choice, detail: question.detail(of: choice),
                                            isExclusive: !question.allowsSeveralChoices)
            }
            TextField("Other answer", text: $customAnswer, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...4)
        }
    }

    private func isPicked(_ choice: String) -> Binding<Bool> {
        Binding {
            picks.contains(choice)
        } set: { isOn in
            if question.allowsSeveralChoices {
                if isOn { picks.insert(choice) } else { picks.remove(choice) }
            } else {
                picks = isOn ? [choice] : []
            }
        }
    }
}
