import SwiftUI

struct SidebarProjectGroupHeader: View {
    let name: String
    let divided: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            if divided {
                Divider().accessibilityHidden(true)
            }
            Text(name).lineLimit(1).truncationMode(.middle)
                .font(Font.caption.weight(.medium))
                .foregroundStyle(Color.textSecondary)
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.horizontal, Spacing.xs)
    }
}
