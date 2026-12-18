#if os(macOS)
import SwiftUI

struct DiffNotesList: View {
    @Bindable var notes: DiffNotes

    let worktree: InspectedWorktree
    let send: () -> Void

    var body: some View {
        VStack(alignment: .trailing, spacing: Spacing.m) {
            ScrollView {
                LazyVStack(spacing: Spacing.s) {
                    ForEach(notes[worktree].ordered) { note in
                        if notes.isEditing(note, listedIn: worktree) {
                            DiffNoteEditor(notes: notes)
                        } else {
                            DiffNoteCard(notes: notes, note: note, worktree: worktree, isListed: true)
                        }
                    }
                }
            }
            Button("Send Notes to Agent…", systemImage: "paperplane", action: send)
                .buttonStyle(.borderedProminent)
        }
        .padding(Spacing.l)
        .frame(width: Dimension.ReviewFixSheet.width * 0.75, height: Dimension.ReviewFixSheet.promptHeight * 1.4)
    }
}
#endif
