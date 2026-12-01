import SwiftUI

struct ReviewThreadDetail: View {
    let thread: ReviewThread
    let root: String
    let bases: [ComparisonBranch]
    let source: any InspectorSource

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            ForEach(thread.comments) { comment in
                ReviewCommentView(comment: comment)
            }
            ReviewReplyComposer(thread: thread, root: root, bases: bases, source: source)
        }
        .padding(.leading, Spacing.m)
        .overlay(alignment: .leading) { Color.fill.frame(width: Stroke.regular) }
    }
}
