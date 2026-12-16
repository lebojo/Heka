#if os(macOS)
import SwiftUI

struct DiffNoteEditor: View {
    @FocusState private var isFocused: Bool

    @Bindable var notes: DiffNotes

    private var isBlank: Bool {
        notes.draftBody.allSatisfy(\.isWhitespace)
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: Spacing.s) {
            TextField("Note for the agent", text: $notes.draftBody, axis: .vertical)
                .lineLimit(2...10)
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
            HStack(spacing: Spacing.s) {
                Button("Cancel", action: notes.cancelDraft)
                Button("Save", action: notes.commitDraft)
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(isBlank)
            }
            .controlSize(.small)
        }
        .padding(Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.fill)
        .onAppear { isFocused = true }
    }
}
#endif
