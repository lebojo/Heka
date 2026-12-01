import SwiftUI

struct DiffFocusHighlight: ViewModifier {
    let isActive: Bool

    func body(content: Content) -> some View {
        content
            .overlay {
                if isActive { Color.focusedPaneFill.allowsHitTesting(false) }
            }
            .overlay(alignment: .leading) {
                if isActive { Color.accentColor.frame(width: Stroke.regular) }
            }
    }
}
