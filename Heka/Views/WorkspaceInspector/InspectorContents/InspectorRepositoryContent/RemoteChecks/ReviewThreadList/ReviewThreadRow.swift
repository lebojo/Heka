import SwiftUI

struct ReviewThreadRow: View {
    @Environment(InspectorPreviews.self) private var previews

    @State private var isExpanded = false

    let thread: ReviewThread
    let root: String
    let bases: [ComparisonBranch]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                Button(action: open) { ReviewThreadSummary(thread: thread) }
                    .buttonStyle(.plain)
                    .help(thread.change == nil ? "Show the thread" : "Open the diff at this comment")
                Button { isExpanded.toggle() } label: {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                }
                .buttonStyle(.borderless)
                .help(isExpanded ? "Hide the thread" : "Show the thread")
                .accessibilityLabel(isExpanded ? "Hide the thread" : "Show the thread")
            }
            if isExpanded {
                ReviewThreadDetail(thread: thread)
            }
        }
    }

    private func open() {
        guard thread.change != nil else { return isExpanded.toggle() }
        previews.review(thread, against: bases, at: root)
    }
}
