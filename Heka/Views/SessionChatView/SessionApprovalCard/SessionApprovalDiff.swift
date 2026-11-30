import SwiftUI

struct SessionApprovalDiff: View {
    @State private var isExpanded = true

    let diff: String

    var body: some View {
        DisclosureGroup("Changes", isExpanded: $isExpanded) {
            ScrollView([.vertical, .horizontal]) {
                Text(verbatim: diff).font(Font.code).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Spacing.m)
            }
            .frame(maxHeight: Dimension.Chat.approvalDiffMaxHeight)
            .background(Color.fill.opacity(0.3), in: RoundedRectangle(cornerRadius: Radius.m))
        }
        .font(Font.caption)
    }
}
