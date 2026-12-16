#if os(macOS)
import SwiftUI

struct DiffNoteThread: View {
    @Environment(DiffNotes.self) private var notes: DiffNotes?

    let site: DiffNoteSite
    let anchors: [DiffNote.Anchor]

    var body: some View {
        if let notes {
            ForEach(anchors, id: \.self) { anchor in
                if notes.isEditing(anchor, in: site.worktree) {
                    DiffNoteEditor(notes: notes)
                } else if let note = notes[site.worktree][anchor] {
                    DiffNoteCard(notes: notes, note: note, worktree: site.worktree, isListed: false)
                }
            }
        }
    }
}
#endif
