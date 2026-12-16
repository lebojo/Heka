#if os(macOS)
import SwiftUI

struct HoverPopoverView: View {
    let markdown: String

    var body: some View {
        ScrollView {
            SessionMarkdown(text: markdown, style: .body)
                .padding(Spacing.l)
        }
        .frame(width: 440)
        .frame(maxHeight: 320)
    }
}
#endif
