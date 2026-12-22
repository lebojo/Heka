import SwiftUI

struct UsageBreakdownRow: View {
    let item: UsageBreakdownItem

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                Text(item.title).font(.callout).lineLimit(1).truncationMode(.tail)
                    .padding(.trailing, Spacing.l).frame(maxWidth: .infinity, alignment: .leading)
                Text(item.totalText).font(.callout).monospacedDigit().foregroundStyle(Color.textSecondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                Text(item.detailText).monospacedDigit().lineLimit(1)
                    .padding(.trailing, Spacing.l).frame(maxWidth: .infinity, alignment: .leading)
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
