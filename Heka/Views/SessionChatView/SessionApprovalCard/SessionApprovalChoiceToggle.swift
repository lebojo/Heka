import SwiftUI

struct SessionApprovalChoiceToggle: View {
    @Binding var isOn: Bool

    let title: String
    let detail: String?
    let isExclusive: Bool

    private var symbol: String {
        switch (isExclusive, isOn) {
        case (true, true): "largecircle.fill.circle"
        case (true, false): "circle"
        case (false, true): "checkmark.square.fill"
        case (false, false): "square"
        }
    }

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            SessionQuestionChoice(option: SessionUserQuestion.Option(label: title, description: detail), symbol: symbol, isSelected: isOn)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
