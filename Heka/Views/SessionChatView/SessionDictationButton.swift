import SwiftUI

struct SessionDictationButton: View {
    @Environment(DictationController.self) private var dictation
    @Environment(SessionChat.self) private var chat
    @Environment(WindowState.self) private var window

    private var target: DictationTarget { .composer(chat.terminal) }

    private var isListening: Bool { dictation.state.isActive && dictation.target == target }

    var body: some View {
        Button { dictation.press(in: target, window: window.id) } label: {
            Image(systemName: isListening ? "stop.circle.fill" : "mic")
                .foregroundStyle(isListening ? Color.danger : Color.textSecondary)
                .frame(width: Dimension.Chat.sendSize, height: Dimension.Chat.sendSize)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .disabled(dictation.state == .finishing || (dictation.state.isActive && !isListening))
        .accessibilityLabel(isListening ? "Stop Dictation" : "Dictate")
        .help(isListening ? "Stop Dictation" : "Dictate (\(ShortcutAction.dictate.symbols))")
    }
}
