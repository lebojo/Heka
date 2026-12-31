#if os(macOS)
import SwiftUI

struct WorkItemDetail: View {
    let item: WorkItem
    let projectID: UUID?

    private var meta: String {
        ([item.source.title, item.container ?? "", item.identifier, item.state] + item.labels).filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(item.title).font(Font.headline).textSelection(.enabled)
                Text(meta).font(Font.caption).foregroundStyle(Color.textSecondary)
            }
            ScrollView {
                if item.details.isEmpty {
                    Text("No description.").font(Font.callout).foregroundStyle(Color.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    SessionMarkdown(text: item.details, style: .body)
                }
            }
            .frame(height: Dimension.TaskSheet.popoverHeight)
            HStack {
                WorkItemActions(item: item, projectID: projectID)
            }
            .buttonStyle(.bordered).controlSize(.small)
        }
        .padding(Spacing.xl)
        .frame(width: Dimension.TaskSheet.popoverWidth)
    }
}
#endif
