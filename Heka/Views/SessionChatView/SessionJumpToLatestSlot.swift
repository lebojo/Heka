import SwiftUI

struct SessionJumpToLatestSlot: View {
    let isVisible: Bool
    let unseenCount: Int
    let jump: () -> Void

    var body: some View {
        VStack {
            if isVisible {
                SessionJumpToLatestButton(unseenCount: unseenCount, jump: jump)
                    .padding(Spacing.l)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(Motion.standard, value: isVisible)
    }
}
