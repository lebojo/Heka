import SwiftUI

struct SessionTerminalPromptKeys: View {
    @Environment(SessionChat.self) private var chat

    var body: some View {
        HStack(spacing: Spacing.s) {
            ForEach(TerminalPrompt.Key.allCases, id: \.self) { key in
                Button { chat.control(key.bytes) } label: {
                    Label { Text(key.title) } icon: { Image(systemName: key.symbol) }
                }
                .labelStyle(.iconOnly)
                .help(Text(key.title))
            }
        }
        .buttonStyle(.bordered).buttonBorderShape(.capsule)
        .controlSize(.small)
    }
}
