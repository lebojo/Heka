import SwiftUI

struct SessionReasoningFade: View {
    let isActive: Bool

    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [Color.black.opacity(0), Color.black], startPoint: .top, endPoint: .bottom)
                .frame(height: isActive ? Spacing.xl : 0)
            Rectangle()
        }
    }
}
