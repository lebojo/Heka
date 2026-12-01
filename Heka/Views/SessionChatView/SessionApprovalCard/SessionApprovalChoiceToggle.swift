import SwiftUI

struct SessionApprovalChoiceToggle: View {
    @Binding var isOn: Bool

    let title: String
    let detail: String?

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            SessionQuestionChoice(option: SessionUserQuestion.Option(label: title, description: detail),
                                  symbol: isOn ? "checkmark.square.fill" : "square", isSelected: isOn)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
