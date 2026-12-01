import SwiftUI

struct SessionJumpToLatestButton: View {
    let unseenCount: Int
    let jump: () -> Void

    var body: some View {
        Button(action: jump) {
            Label {
                HStack(spacing: Spacing.s) {
                    Text("Jump to Latest")
                    if unseenCount > 0 {
                        Text(unseenCount, format: .number)
                            .monospacedDigit()
                            .padding(.horizontal, Spacing.s)
                            .background(Color.badgeFill, in: Capsule())
                    }
                }
            } icon: {
                Image(systemName: "arrow.down")
            }
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .font(Font.caption)
        .shadow(color: Color.popupShadow, radius: Spacing.m, y: Spacing.xs)
        .help("Jump to Latest")
        .accessibilityValue(unseenCount > 0 ? Text("\(unseenCount) new") : Text(verbatim: ""))
    }
}
