import SwiftUI

struct DiffReviewBanner: View {
    let thread: ReviewThread

    private var comments: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(thread.location ?? String(localized: "General comment"))
                .font(.captionMono).foregroundStyle(Color.textSecondary).lineLimit(1).truncationMode(.middle)
            ForEach(thread.comments) { comment in
                ReviewCommentView(comment: comment)
            }
        }
        .padding(.horizontal, Spacing.l).padding(.vertical, Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            comments
            ScrollView { comments }
        }
        .frame(maxHeight: Dimension.DiffSheet.reviewMaxHeight)
        .background(Material.bar)
    }
}
