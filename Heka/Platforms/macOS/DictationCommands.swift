import SwiftUI

struct DictationCommands: Commands {
    let dictation: DictationController
    let store: WorkspaceStore

    private static var isKeyRepeat: Bool {
        guard let event = NSApp.currentEvent, event.type == .keyDown else { return false }
        return event.isARepeat
    }

    var body: some Commands {
        CommandGroup(after: .textEditing) {
            Button("Dictate") {
                let window = store.activeWindow.id
                dictation.press(in: DictationFocus.target(composer: dictation.focusedComposer, composerWindow: dictation.composerWindow, window: window),
                                window: window, isRepeat: Self.isKeyRepeat)
            }
            .keyboardShortcut(.dictate)
        }
    }
}
