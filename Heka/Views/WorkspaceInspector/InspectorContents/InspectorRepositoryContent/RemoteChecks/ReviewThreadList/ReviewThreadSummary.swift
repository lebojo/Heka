import SwiftUI

struct ReviewThreadSummary: View {
    let thread: ReviewThread

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            HStack(spacing: Spacing.xs) {
                HStack(spacing: Spacing.xs) {
                    Text(thread.location ?? String(localized: "General comment"))
                        .font(.captionMono).lineLimit(1).truncationMode(.middle)
                    if thread.isResolved {
                        Label("Resolved", systemImage: "checkmark.circle").font(.caption).foregroundStyle(Color.success)
                    } else if thread.isOutdated {
                        Text("Outdated").font(.caption).foregroundStyle(Color.warning)
                    }
                }
                .padding(.trailing, Spacing.m).frame(maxWidth: .infinity, alignment: .leading)
                if thread.comments.count > 1 {
                    Label { Text(thread.comments.count, format: .number) } icon: { Image(systemName: "bubble.left.and.bubble.right") }
                        .font(.caption).foregroundStyle(Color.textSecondary)
                        .accessibilityLabel("\(thread.comments.count) comments")
                }
            }
            if let latest = thread.latest {
                HStack(spacing: Spacing.xs) {
                    Text(latest.author).fontWeight(.semibold)
                    Text(latest.excerpt).lineLimit(1)
                }
                .font(.callout)
            }
        }
        .foregroundStyle(thread.isResolved ? Color.textSecondary : Color.textPrimary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}
