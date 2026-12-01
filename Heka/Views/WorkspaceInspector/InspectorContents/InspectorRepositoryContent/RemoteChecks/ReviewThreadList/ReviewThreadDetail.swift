import SwiftUI

struct ReviewThreadDetail: View {
    let thread: ReviewThread

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            ForEach(thread.comments) { comment in
                ReviewCommentView(comment: comment)
            }
        }
        .padding(.leading, Spacing.m)
        .overlay(alignment: .leading) { Color.fill.frame(width: Stroke.regular) }
    }
}
