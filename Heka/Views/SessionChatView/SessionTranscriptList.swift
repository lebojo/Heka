import SwiftUI

struct SessionTranscriptList: View {
    @State private var follow = ScrollFollow()
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var scrollPhase = ScrollPhase.idle
    @State private var expansion = SessionTranscriptExpansion()
    @State private var items: [SessionTranscriptItem] = []

    let messages: [SessionMessage]
    let pending: [PendingChatMessage]
    let approvals: [AgentApproval]
    let source: SessionChatSource
    let isNative: Bool
    let canRespond: Bool
    let showsTypingIndicator: Bool

    private var emptyDescription: Text {
        if source.agent == nil { return Text("Write to continue working on the Mac.") }
        return isNative ? Text("Messages, tools and approval requests from this session will appear here.")
            : Text("Messages from this session will appear here. Interactive menus are available in Terminal.")
    }

    private var itemIDs: [String] { messages.map(\.id) + approvals.map(\.id) }

    private var questionsAskedInCards: Set<String> {
        Set(approvals.compactMap { $0.kind == .question ? $0.toolCallID.map { "tool:\($0)" } : nil })
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Spacing.xxl) {
                if messages.isEmpty && pending.isEmpty && approvals.isEmpty {
                    ContentUnavailableView(source.agent.map { "\($0.title) Conversation" } ?? "The Session Is Ready",
                                           systemImage: "bubble.left.and.bubble.right",
                                           description: emptyDescription)
                }
                ForEach(items) { item in
                    if !questionsAskedInCards.contains(item.id) {
                        SessionTranscriptRow(item: item, agent: source.agent)
                    }
                }
                ForEach(approvals) { approval in
                    SessionApprovalCard(approval: approval, isEnabled: canRespond)
                }
                ForEach(pending) { message in
                    SessionPendingMessage(message: message)
                }
                TypingIndicatorSlot(isVisible: showsTypingIndicator)
            }
            .frame(maxWidth: Dimension.Chat.readableWidth)
            .padding(Spacing.xl)
            .frame(maxWidth: .infinity)
        }
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom)
        .scrollDismissesKeyboard(.interactively)
        .onScrollPhaseChange { _, phase in scrollPhase = phase }
        .onScrollGeometryChange(for: ScrollFollow.Metrics.self, of: ScrollFollow.Metrics.init) { _, metrics in
            if follow.observe(metrics, isUserScrolling: scrollPhase.isUserDriven, itemIDs: itemIDs) {
                position.scrollTo(edge: .bottom)
            }
        }
        .onChange(of: messages, initial: true) { old, new in
            items = SessionTranscriptItem.items(from: new)
            if !new.isEmpty && Set(old.map(\.id)).isDisjoint(with: new.map(\.id)) { landOnLatest() }
        }
        .onChange(of: pending.count) { old, new in
            if new > old { jumpToLatest() }
        }
        .overlay(alignment: .bottom) {
            SessionJumpToLatestSlot(isVisible: !follow.isFollowing, unseenCount: follow.unseenCount(of: itemIDs)) { jumpToLatest() }
        }
        .environment(expansion)
    }

    private func landOnLatest() {
        follow.resume()
        position.scrollTo(edge: .bottom)
    }

    private func jumpToLatest() {
        follow.resume()
        withAnimation(Motion.standard) { position.scrollTo(edge: .bottom) }
    }
}
