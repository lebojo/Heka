import SwiftUI

struct UsageBreakdownList: View {
    @State private var isExpanded = false

    let breakdown: UsageBreakdown

    private var limit: Int? {
        guard let limit = breakdown.collapsedLimit, breakdown.items.count > limit else { return nil }
        return limit
    }
    private var visibleItems: [UsageBreakdownItem] {
        guard let limit, !isExpanded else { return breakdown.items }
        return Array(breakdown.items.prefix(limit))
    }
    private var toggleTitle: String {
        isExpanded ? String(localized: "Show Less") : String(localized: "Show More")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(breakdown.title).font(.label)
                Text(breakdown.detail).font(.caption).foregroundStyle(Color.textSecondary)
            }
            ForEach(visibleItems) { item in
                UsageBreakdownRow(item: item)
            }
            if limit != nil {
                Button(toggleTitle) { isExpanded.toggle() }
                    .buttonStyle(.link)
                    .font(.caption)
            }
        }
    }
}
