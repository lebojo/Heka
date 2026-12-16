import SwiftUI

struct DictationCommands: Commands {
    let dictation: DictationController

    var body: some Commands {
        CommandGroup(after: .textEditing) {
            Button("Dictate") {
                dictation.press(in: DictationFocus.target(composer: dictation.focusedComposer), isRepeat: NSApp.currentEvent?.isARepeat == true)
            }
            .keyboardShortcut(.dictate)
        }
    }
}
