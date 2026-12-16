#if os(macOS)
import SwiftUI

struct WorkItemPageRows: View {
    let page: WorkItemPage
    let projectID: UUID?
    let query: String

    private var items: [WorkItem] { page.items.filter { $0.matches(query) } }

    var body: some View {
        let items = items
        ForEach(items) { item in
            WorkItemRow(item: item, projectID: projectID)
        }
        if items.isEmpty {
            Text(query.isEmpty ? "Nothing is assigned to you." : "No Results")
                .font(Font.callout).foregroundStyle(Color.textSecondary)
        }
        if page.isTruncated {
            Text("Showing the first \(page.items.count) tasks. Open the source to see the others.")
                .font(Font.caption).foregroundStyle(Color.textSecondary)
        }
    }
}
#endif
