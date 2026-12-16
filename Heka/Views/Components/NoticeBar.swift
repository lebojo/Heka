import SwiftUI

struct NoticeBar: ViewModifier {
    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            content
                .font(.callout).foregroundStyle(Color.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal).padding(.vertical, Spacing.xs)
            Divider()
        }
    }
}

extension View {
    func noticeBar() -> some View { modifier(NoticeBar()) }
}
