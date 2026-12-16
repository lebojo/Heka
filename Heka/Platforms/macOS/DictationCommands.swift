import SwiftUI

struct DictationCommands: Commands {
    let dictation: DictationController

    private static var isKeyRepeat: Bool {
        guard let event = NSApp.currentEvent, event.type == .keyDown else { return false }
        return event.isARepeat
    }

    var body: some Commands {
        CommandGroup(after: .textEditing) {
            Button("Dictate") {
                dictation.press(in: DictationFocus.target(composer: dictation.focusedComposer), isRepeat: Self.isKeyRepeat)
            }
            .keyboardShortcut(.dictate)
        }
    }
}
