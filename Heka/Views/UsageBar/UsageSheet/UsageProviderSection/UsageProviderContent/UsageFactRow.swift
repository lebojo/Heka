import SwiftUI

struct UsageFactRow: View {
    let fact: UsageFact

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(alignment: .firstTextBaseline) {
                Text(fact.title).font(.label)
                Spacer()
                Text(fact.value).font(.callout).foregroundStyle(Color.textSecondary)
            }
            if let detail = fact.detail {
                Text(detail).font(.caption).foregroundStyle(Color.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
