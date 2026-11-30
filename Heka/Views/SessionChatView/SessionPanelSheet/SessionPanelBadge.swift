import SwiftUI

struct SessionPanelBadge: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(Font.xs)
            .foregroundStyle(Color.textSecondary)
            .padding(.horizontal, Spacing.xs)
            .padding(.vertical, Spacing.xxs)
            .background(Color.fill, in: Capsule())
    }
}
