import SwiftUI

struct SidebarStatusHeader: View {
    let status: AgentStatus
    let count: Int

    var body: some View {
        HStack(spacing: Spacing.s) {
            Circle().fill(status.color)
                .frame(width: Dimension.Badge.statusDotSize, height: Dimension.Badge.statusDotSize)
            Text(status.title)
                .padding(.trailing, Spacing.s + Spacing.xs).frame(maxWidth: .infinity, alignment: .leading)
            Text(count, format: .number).monospacedDigit()
        }
        .font(Font.caption.weight(.medium))
        .foregroundStyle(Color.textSecondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(status.title), \(count) terminals")
        .accessibilityAddTraits(.isHeader)
    }
}
