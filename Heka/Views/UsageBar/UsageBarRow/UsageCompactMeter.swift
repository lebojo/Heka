import SwiftUI

struct UsageCompactMeter: View {
    let window: UsageWindow
    let title: String

    var body: some View {
        HStack(spacing: Spacing.xs) {
            Text(title).foregroundStyle(Color.textSecondary)
            UsageGauge(fraction: window.fraction, level: window.level)
            Text(window.percentText)
                .monospacedDigit()
                .foregroundStyle(window.level == .comfortable ? Color.textSecondary : window.level.tint)
                .frame(minWidth: Dimension.Usage.percentMinWidth, alignment: .trailing)
        }
        .font(.xs)
        .help(window.kind.title)
    }
}
