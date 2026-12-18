#if os(macOS)
import SwiftUI

struct WorkItemSectionView: View {
    @Environment(WorkItemStore.self) private var work

    let section: WorkItemSection
    let query: String

    var body: some View {
        Section {
            switch section.outcome {
            case nil where work.isRefreshing:
                ProgressView().controlSize(.small)
            case nil:
                Text("Not loaded. Refresh to try again.").font(Font.callout).foregroundStyle(Color.textSecondary)
            case .failed(let error):
                WorkItemFailureRow(error: error)
            case .loaded(let page):
                WorkItemPageRows(page: page, projectID: section.projectID, query: query)
            }
        } header: {
            Text(section.title)
        }
    }
}
#endif
