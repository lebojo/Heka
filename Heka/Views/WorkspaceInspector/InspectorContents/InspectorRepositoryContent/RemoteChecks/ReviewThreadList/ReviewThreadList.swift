import SwiftUI

struct ReviewThreadList: View {
    let hosting: GitHosting
    let threads: [ReviewThread]
    let error: String?
    let root: String
    let bases: [ComparisonBranch]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(hosting.reviewThreadsTitle(count: threads.count)).font(.sectionTitle)
            if let error {
                InspectorNotice(title: hosting.reviewsUnavailableTitle, error: error)
            } else if threads.isEmpty {
                Text(hosting.noReviewThreadsMessage).font(.callout).foregroundStyle(Color.textSecondary)
            }
            ForEach(threads) { thread in
                ReviewThreadRow(thread: thread, root: root, bases: bases)
            }
        }
    }
}
