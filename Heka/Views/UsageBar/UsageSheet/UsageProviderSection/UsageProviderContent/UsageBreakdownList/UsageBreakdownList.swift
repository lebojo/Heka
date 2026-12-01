import SwiftUI

struct UsageBreakdownList: View {
    let breakdown: UsageBreakdown

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(breakdown.title).font(.label)
                Text(breakdown.detail).font(.caption).foregroundStyle(Color.textSecondary)
            }
            ForEach(breakdown.items) { item in
                UsageBreakdownRow(item: item)
            }
        }
    }
}
