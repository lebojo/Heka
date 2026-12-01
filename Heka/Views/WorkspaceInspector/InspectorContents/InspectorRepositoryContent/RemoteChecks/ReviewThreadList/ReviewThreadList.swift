import SwiftUI

struct ReviewThreadList: View {
    @State private var selection: Set<String> = []

    let hosting: GitHosting
    let threads: [ReviewThread]
    let error: String?
    let root: String
    let bases: [ComparisonBranch]
    let source: any InspectorSource

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(hosting.reviewThreadsTitle(count: threads.count)).font(.sectionTitle)
            if let error {
                InspectorNotice(title: hosting.reviewsUnavailableTitle, error: error)
            } else if threads.isEmpty {
                Text(hosting.noReviewThreadsMessage).font(.callout).foregroundStyle(Color.textSecondary)
            }
            #if os(macOS)
            if source.canWriteRepository, !threads.isEmpty {
                ReviewFixBar(selection: $selection, threads: threads, source: source)
            }
            #endif
            ForEach(threads) { thread in
                ReviewThreadRow(isSelected: $selection[contains: thread.id], thread: thread, root: root, bases: bases, source: source)
            }
        }
    }
}
