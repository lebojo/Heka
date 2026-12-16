import SwiftUI

struct FileDragSource: ViewModifier {
    let url: URL
    let isEnabled: Bool

    func body(content: Content) -> some View {
        if isEnabled { content.draggable(url) } else { content }
    }
}
