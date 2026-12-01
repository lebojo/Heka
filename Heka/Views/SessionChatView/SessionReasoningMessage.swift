import SwiftUI

struct SessionReasoningMessage: View {
    @State private var follow = ScrollFollow()
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var scrollPhase = ScrollPhase.idle

    let text: String

    private var isOverflowing: Bool { follow.metrics?.isOverflowing ?? false }
    private var fadesTop: Bool { isOverflowing && !(follow.metrics?.isAtTop ?? true) }

    var body: some View {
        ScrollView {
            SessionMarkdown(text: text, style: .reasoning)
        }
        .frame(maxHeight: Dimension.Chat.reasoningMaxHeight)
        .fixedSize(horizontal: false, vertical: true)
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom)
        .scrollDisabled(!isOverflowing)
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.visible)
        .scrollIndicatorsFlash(trigger: isOverflowing)
        .mask { SessionReasoningFade(isActive: fadesTop) }
        .onScrollPhaseChange { _, phase in scrollPhase = phase }
        .onScrollGeometryChange(for: ScrollFollow.Metrics.self, of: ScrollFollow.Metrics.init) { _, metrics in
            if follow.observe(metrics, isUserScrolling: scrollPhase.isUserDriven) {
                position.scrollTo(edge: .bottom)
            }
        }
    }
}
