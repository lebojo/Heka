import SwiftUI

struct ReviewCommentView: View {
    let comment: ReviewComment

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            HStack(spacing: Spacing.xs) {
                HStack(spacing: Spacing.xs) {
                    Text(comment.author).font(.label)
                    if let date = comment.createdAt {
                        Text(date, format: .relative(presentation: .named)).font(.caption).foregroundStyle(Color.textSecondary)
                    }
                }
                .padding(.trailing, Spacing.m).frame(maxWidth: .infinity, alignment: .leading)
                if let url = comment.url.flatMap(URL.init(string:)) {
                    Link(destination: url) { Image(systemName: "arrow.up.right.square") }
                        .help("Open in Browser").accessibilityLabel("Open in Browser")
                }
            }
            Text(comment.formattedBody)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }
}
