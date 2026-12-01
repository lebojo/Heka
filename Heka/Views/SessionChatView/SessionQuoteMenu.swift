import SwiftUI

struct SessionQuoteMenu: ViewModifier {
    let text: String
    let canQuote: Bool
    let quote: () -> Void

    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .contextMenu {
                Button("Copy Message", systemImage: "doc.on.doc") { PlatformClipboard.copy(text) }
                if canQuote {
                    Button("Quote", systemImage: "text.quote", action: quote)
                }
            }
        #else
        content
        #endif
    }
}
