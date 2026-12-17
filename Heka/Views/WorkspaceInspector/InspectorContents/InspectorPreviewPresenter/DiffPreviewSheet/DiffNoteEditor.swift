#if os(macOS)
import SwiftUI

struct DiffNoteEditor: View {
    @State private var isConfirmingDelete = false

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
                if isBlank, notes.isEditingExistingNote {
                    Button("Delete Note…", role: .destructive) { isConfirmingDelete = true }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.danger)
                } else {
                    Button("Save", action: notes.commitDraft)
                        .keyboardShortcut(.return, modifiers: .command)
                        .buttonStyle(.borderedProminent)
                        .disabled(isBlank)
                }
            }
            .controlSize(.small)
        }
        .padding(Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.fill)
        .onAppear { isFocused = true }
        .confirmationDialog("Delete this note?", isPresented: $isConfirmingDelete) {
            Button("Delete Note", role: .destructive, action: notes.deleteDraftedNote)
        } message: {
            Text("You emptied the note. Delete it, or cancel to keep its previous text.")
        }
    }
}
#endif
