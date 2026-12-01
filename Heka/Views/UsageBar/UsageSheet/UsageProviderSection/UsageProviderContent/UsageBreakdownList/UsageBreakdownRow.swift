import SwiftUI

struct UsageBreakdownRow: View {
    let item: UsageBreakdownItem

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                Text(item.title).font(.callout).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: Spacing.s)
                Text(item.totalText).font(.callout).monospacedDigit().foregroundStyle(Color.textSecondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                Text(item.detailText).monospacedDigit().lineLimit(1)
                Spacer(minLength: Spacing.s)
                if let date = item.date {
                    Text(date.formatted(.relative(presentation: .named)))
                }
            }
            .font(.caption).foregroundStyle(Color.textSecondary)
        }
        .help(item.title)
        .accessibilityElement(children: .combine)
    }
}
