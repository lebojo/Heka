import SwiftUI

struct UsageWindowRow: View {
    let window: UsageWindow
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(alignment: .firstTextBaseline) {
                Text(window.kind.title).font(.label)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("\(window.percentText) used")
                    .font(.callout).monospacedDigit()
                    .foregroundStyle(window.level == .comfortable ? Color.textPrimary : window.level.tint)
            }
            UsageGauge(fraction: window.fraction, level: window.level)
            HStack(alignment: .firstTextBaseline) {
                Text(window.amount?.text ?? window.kind.detail).monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let countdown = window.resetText(from: now), let date = window.resetDateText(from: now) {
                    Text("Resets in \(countdown) (\(date))").monospacedDigit()
                }
            }
            .font(.caption).foregroundStyle(Color.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }
}
