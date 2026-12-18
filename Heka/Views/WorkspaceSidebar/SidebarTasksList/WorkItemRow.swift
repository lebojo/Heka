#if os(macOS)
import SwiftUI

struct WorkItemRow: View {
    @State private var showsDetail = false

    let item: WorkItem
    let projectID: UUID?

    private var subtitle: String {
        ([item.identifier, item.state] + item.labels.prefix(2)).filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        Button { showsDetail = true } label: {
            HStack(spacing: Spacing.s) {
                WorkItemSourceIcon(item: item)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(item.title).lineLimit(2)
                    Text(subtitle).font(Font.s).foregroundStyle(Color.textSecondary).lineLimit(1).truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, Spacing.xxs).padding(.horizontal, Spacing.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showsDetail, arrowEdge: .trailing) {
            WorkItemDetail(item: item, projectID: projectID)
        }
        .contextMenu { WorkItemActions(item: item, projectID: projectID) }
        .accessibilityLabel("\(item.identifier) \(item.title)")
        .accessibilityValue(subtitle)
    }
}
#endif
