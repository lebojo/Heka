#if os(macOS)
import SwiftUI

struct PagerLayer: ViewModifier {
    @Environment(SidebarPager.self) private var pager

    let isIncoming: Bool

    private var opacity: CGFloat {
        if isIncoming { return pager.peekOpacity }
        return pager.fades ? 1 - pager.peekOpacity : 1
    }

    func body(content: Content) -> some View {
        content
            .offset(x: pager.offset + (isIncoming ? pager.incomingSide * pager.width : 0))
            .opacity(opacity)
            .allowsHitTesting(!isIncoming)
            .accessibilityHidden(isIncoming)
    }
}
#endif
