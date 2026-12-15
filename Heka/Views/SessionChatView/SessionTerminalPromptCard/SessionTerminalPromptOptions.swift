import SwiftUI

struct SessionTerminalPromptOptions: View {
    @Environment(SessionChat.self) private var chat

    let options: [TerminalPrompt.Option]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            ForEach(options) { option in
                Button { chat.control(TerminalPrompt.digit(option.number)) } label: {
                    Text(verbatim: "\(option.number). \(option.label)")
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.bordered)
                .tint(option.isSelected ? Color.accentColor : nil)
                .accessibilityAddTraits(option.isSelected ? .isSelected : [])
            }
        }
        .controlSize(.small)
    }
}
