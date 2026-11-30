import SwiftUI

struct SessionApprovalDetails: View {
    let approval: AgentApproval

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            if let detail = approval.detail, !detail.isEmpty {
                Text(verbatim: detail).foregroundStyle(Color.textSecondary).textSelection(.enabled)
            }
            if let command = approval.command, !command.isEmpty {
                Text(verbatim: command).font(Font.code).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Spacing.m)
                    .background(Color.fill.opacity(0.3), in: RoundedRectangle(cornerRadius: Radius.m))
            }
            ForEach(approval.paths, id: \.self) { path in
                Label {
                    Text(verbatim: path).font(Font.code).textSelection(.enabled)
                } icon: {
                    Image(systemName: "doc")
                }
                .foregroundStyle(Color.textSecondary)
            }
            if let diff = approval.diff, !diff.isEmpty {
                SessionApprovalDiff(diff: diff)
            }
        }
    }
}
