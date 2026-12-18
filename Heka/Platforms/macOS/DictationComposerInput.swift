import SwiftUI

struct DictationComposerInput: ViewModifier {
    @Environment(DictationController.self) private var dictation
    @Environment(WindowState.self) private var window

    @Binding var text: String
    @Binding var selection: TextSelection?

    let terminal: UUID
    var isFocused: FocusState<Bool>.Binding

    func body(content: Content) -> some View {
        content
            .onChange(of: dictation.delivery) { _, delivery in
                guard let delivery, delivery.target == .composer(terminal), dictation.windowID == nil || dictation.windowID == window.id else { return }
                insert(delivery.text)
            }
            .onChange(of: isFocused.wrappedValue) { _, focused in
                if focused {
                    dictation.focusedComposer = terminal
                    dictation.composerWindow = window.id
                } else if dictation.focusedComposer == terminal {
                    dictation.focusedComposer = nil
                    dictation.composerWindow = nil
                }
            }
            .onAppear { dictation.composerAppeared(terminal) }
            .onDisappear { dictation.composerDisappeared(terminal) }
    }

    private func insert(_ dictated: String) {
        var range: Range<String.Index>?
        if case .selection(let selected) = selection?.indices { range = selected }
        let edit = DictationInsertion.inserting(dictated, into: text, at: range, joiner: DictationSettings(defaults: .standard).joiner)
        text = edit.text
        selection = TextSelection(insertionPoint: edit.text.index(edit.text.startIndex, offsetBy: edit.caret))
        isFocused.wrappedValue = true
    }
}

extension View {
    func acceptsDictation(terminal: UUID, text: Binding<String>, selection: Binding<TextSelection?>,
                          isFocused: FocusState<Bool>.Binding) -> some View {
        modifier(DictationComposerInput(text: text, selection: selection, terminal: terminal, isFocused: isFocused))
    }
}
