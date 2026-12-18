#if os(macOS)
import SwiftUI

struct DiffNoteCard: View {
    let notes: DiffNotes
    let note: DiffNote
    let worktree: InspectedWorktree
    let isListed: Bool

    private var location: String {
        let side = note.anchor.side == .old ? String(localized: "old side") : String(localized: "new side")
        return "\(note.location) (\(side))"
    }

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.s) {
            Image(systemName: "text.bubble").foregroundStyle(Color.textSecondary)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                if isListed {
                    Text(location).font(.captionMono).foregroundStyle(Color.textSecondary).lineLimit(1).truncationMode(.middle)
                }
                if note.isOutdated {
                    Label("Outdated: this line is no longer in the diff. The note is still sent.", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(Color.warning)
                }
                Text(note.body).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Edit Note", systemImage: "pencil") { notes.edit(note, in: worktree, listed: isListed) }
            Button("Delete Note", systemImage: "trash") { notes.remove([note.id], in: worktree) }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.fill)
    }
}
#endif
