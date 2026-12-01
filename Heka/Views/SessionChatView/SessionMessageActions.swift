import SwiftUI

struct SessionMessageActions: ViewModifier {
    @Environment(SessionChat.self) private var chat: SessionChat?

    @State private var isQuoting = false
    @State private var isHovered = false

    let message: SessionMessage
    let agent: ConversationAgent?

    private var canQuote: Bool { chat != nil && agent != nil }

    private var showsButtons: Bool {
        #if os(macOS)
        isHovered || isQuoting
        #else
        true
        #endif
    }

    private var hasButtons: Bool {
        #if os(macOS)
        message.kind == .assistant
        #else
        true
        #endif
    }

    func body(content: Content) -> some View {
        if message.isQuotable {
            content
                .overlay(alignment: .topTrailing) {
                    if hasButtons {
                        HStack(spacing: Spacing.s) {
                            SessionCopyButton(text: message.text)
                            if canQuote {
                                Button("Quote", systemImage: "text.quote") { isQuoting = true }
                                    .help("Quote")
                            }
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .font(Font.caption)
                        .foregroundStyle(Color.textSecondary)
                        .opacity(showsButtons ? 1 : 0)
                    }
                }
                .modifier(SessionQuoteMenu(text: message.text, canQuote: canQuote) { isQuoting = true })
                .popover(isPresented: $isQuoting, attachmentAnchor: .point(.topTrailing)) {
                    if let chat {
                        SessionQuotePopover(message: message, terminal: chat.terminal)
                            .presentationCompactAdaptation(.popover)
                    }
                }
                .onHover { isHovered = $0 }
        } else {
            content
        }
    }
}

extension View {
    func messageActions(_ message: SessionMessage, agent: ConversationAgent?) -> some View {
        modifier(SessionMessageActions(message: message, agent: agent))
    }
}
