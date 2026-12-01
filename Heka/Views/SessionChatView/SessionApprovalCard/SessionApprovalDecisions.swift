import SwiftUI

struct SessionApprovalDecisions: View {
    @Environment(SessionChat.self) private var chat

    let approval: AgentApproval
    let isEnabled: Bool

    private var buttons: some View {
        ForEach(approval.shownDecisions, id: \.self) { decision in
            SessionApprovalButton(approval: approval, response: .decision(decision), title: approval.title(for: decision),
                                  role: decision.role, isPrimary: decision.isPrimary)
        }
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.m) { buttons }
            VStack(alignment: .leading, spacing: Spacing.m) { buttons }
        }
        .controlSize(.small)
        .disabled(!isEnabled || chat.isAnswering(approval))
    }
}
