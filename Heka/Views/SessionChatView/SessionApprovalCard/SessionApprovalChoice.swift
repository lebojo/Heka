import SwiftUI

struct SessionApprovalChoice: View {
    let approval: AgentApproval
    let choice: String

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            SessionApprovalButton(approval: approval, response: .answer(choice), title: choice, role: nil, isPrimary: false)
            if let detail = approval.detail(of: choice) {
                Text(verbatim: detail)
                    .font(Font.caption)
                    .foregroundStyle(Color.textSecondary)
                    .textSelection(.enabled)
            }
        }
    }
}
