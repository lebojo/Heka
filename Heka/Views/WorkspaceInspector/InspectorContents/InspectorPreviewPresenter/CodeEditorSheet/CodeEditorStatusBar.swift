#if os(macOS)
import SwiftUI

struct CodeEditorStatusBar: View {
    let buffer: EditorBuffer
    let language: EditorLanguage?
    let navigator: CodeNavigator?
    let hint: String?

    private var indentation: LocalizedStringKey {
        switch buffer.format.indentation {
        case .tabs: "Tabs"
        case .spaces(let count): "\(count) spaces"
        }
    }

    var body: some View {
        HStack(spacing: Spacing.l) {
            if let vim = buffer.vim {
                Text(verbatim: vim.status).fontWeight(.semibold)
                if let message = vim.message { Text(message) }
            }
            Text("Line \(buffer.position.line), Column \(buffer.position.column)")
            Text(verbatim: navigator?.status ?? hint ?? "").lineLimit(1).truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: buffer.format.lineEnding == .crlf ? "CRLF" : "LF")
            Text(indentation)
            if let language {
                Text(verbatim: language.name)
            } else {
                Text("Plain Text")
            }
        }
        .font(.caption).monospacedDigit().foregroundStyle(Color.textSecondary)
        .padding(.horizontal).padding(.vertical, Spacing.xs)
    }
}
#endif
