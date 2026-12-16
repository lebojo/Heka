import SwiftUI

struct SessionApprovalCard: View {
    let approval: AgentApproval
    let isEnabled: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            Label {
                Text(verbatim: approval.title).font(Font.chatQuestion)
            } icon: {
                Image(systemName: approval.kind.symbol).foregroundStyle(Color.accentColor)
            }
            SessionApprovalDetails(approval: approval)
            if let questions = approval.questions {
                SessionApprovalQuestions(approval: approval, questions: questions, isEnabled: isEnabled)
            } else if approval.kind == .question {
                SessionApprovalAnswers(approval: approval, isEnabled: isEnabled)
            }
            if !approval.shownDecisions.isEmpty {
                SessionApprovalDecisions(approval: approval, isEnabled: isEnabled)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.l)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.l))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.l).strokeBorder(Color.accentColor.opacity(0.3), lineWidth: Stroke.hairline)
        }
        .accessibilityElement(children: .contain)
    }
}
