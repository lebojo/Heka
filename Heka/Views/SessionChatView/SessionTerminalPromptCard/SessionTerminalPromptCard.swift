import SwiftUI

struct SessionTerminalPromptCard: View {
    let prompt: TerminalPrompt
    let isEnabled: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Label("The agent is waiting for an answer in the terminal", systemImage: "terminal")
                .font(Font.chatQuestion)
                .labelStyle(.titleAndIcon)
            ScrollView {
                Text(verbatim: prompt.lines.joined(separator: "\n"))
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(.bottom)
            .frame(maxHeight: Dimension.Chat.approvalDiffMaxHeight)
            .fixedSize(horizontal: false, vertical: true)
            if !prompt.options.isEmpty {
                SessionTerminalPromptOptions(options: prompt.options)
            }
            SessionTerminalPromptKeys()
        }
        .disabled(!isEnabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.l)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.l))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.l).strokeBorder(Color.accentColor.opacity(0.3), lineWidth: Stroke.hairline)
        }
        .accessibilityElement(children: .contain)
    }
}
