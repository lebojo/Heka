import Foundation

extension SessionMessage {
    var quoteFormat: ChatQuote.Format? {
        switch presentation {
        case .input, .assistant, .reasoning: .prose
        case .tool, .app, .output, .commandResult: .code(language: nil)
        case .notice: .prose
        case .question: nil
        }
    }

    var isQuotable: Bool {
        quoteFormat != nil && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
