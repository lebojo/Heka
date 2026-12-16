#if os(macOS)
import SwiftUI

enum PagerRole {
    case current, incoming
}

struct PagerLayer: ViewModifier {
    let pager: SidebarPager
    let role: PagerRole

    func body(content: Content) -> some View {
        switch role {
        case .current:
            content.offset(x: pager.offset)
        case .incoming:
            content
                .offset(x: pager.offset + pager.incomingSide * pager.width)
                .opacity(pager.peekOpacity)
        }
    }
}
#endif
