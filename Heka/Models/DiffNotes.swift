import Foundation
import Observation

@MainActor @Observable final class DiffNotes {
    struct Draft: Equatable, Sendable {
        let worktree: InspectedWorktree
        let anchor: DiffNote.Anchor
        let noteID: UUID?
        let text: String
        let quote: String
        let isListed: Bool
    }

    private(set) var sets: [InspectedWorktree: DiffNoteSet] = [:]
    private(set) var draft: Draft?
    var draftBody = ""
    var fix: ReviewFixDraft?
    var fixWorktree: InspectedWorktree?

    var count: Int { sets.values.reduce(hasPendingDraft ? 1 : 0) { $0 + $1.count } }
    var isEmpty: Bool { count == 0 }

    private var trimmedDraft: String { draftBody.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var hasPendingDraft: Bool { draft?.noteID == nil && draft != nil && !trimmedDraft.isEmpty }

    subscript(worktree: InspectedWorktree) -> DiffNoteSet { sets[worktree] ?? DiffNoteSet() }

    func isEditing(_ anchor: DiffNote.Anchor, in worktree: InspectedWorktree) -> Bool {
        guard let draft else { return false }
        return !draft.isListed && draft.worktree == worktree && draft.anchor == anchor
    }

    func isEditing(_ note: DiffNote, listedIn worktree: InspectedWorktree) -> Bool {
        guard let draft else { return false }
        return draft.isListed && draft.worktree == worktree && draft.noteID == note.id
    }

    func annotate(_ anchor: DiffNote.Anchor, text: String, quote: String, in worktree: InspectedWorktree) {
        commitDraft()
        let existing = self[worktree][anchor]
        draft = Draft(worktree: worktree, anchor: anchor, noteID: existing?.id, text: text, quote: quote, isListed: false)
        draftBody = existing?.body ?? ""
    }

    func edit(_ note: DiffNote, in worktree: InspectedWorktree, listed: Bool) {
        commitDraft()
        draft = Draft(worktree: worktree, anchor: note.anchor, noteID: note.id, text: note.text, quote: note.quote, isListed: listed)
        draftBody = note.body
    }

    func commitDraft() {
        guard let draft else { return }
        let body = trimmedDraft
        if !body.isEmpty {
            if let id = draft.noteID {
                sets[draft.worktree, default: DiffNoteSet()].update(id, body: body)
            } else {
                sets[draft.worktree, default: DiffNoteSet()].save(body, at: draft.anchor, text: draft.text, quote: draft.quote)
            }
        }
        cancelDraft()
    }

    var isEditingExistingNote: Bool { draft?.noteID != nil }

    func deleteDraftedNote() {
        guard let draft, let id = draft.noteID else { return }
        remove([id], in: draft.worktree)
    }

    func cancelDraft() {
        draft = nil
        draftBody = ""
    }

    func remove(_ ids: Set<UUID>, in worktree: InspectedWorktree) {
        if let id = draft?.noteID, ids.contains(id) { cancelDraft() }
        sets[worktree]?.remove(ids)
        if sets[worktree]?.isEmpty == true { sets[worktree] = nil }
    }

    func reanchor(in worktree: InspectedWorktree, path: String, sections: [GitDiffSection], covering kinds: Set<GitDiffSection.Kind>) {
        if var set = sets[worktree] {
            set.reanchor(path: path, sections: sections, covering: kinds)
            if set != sets[worktree] { sets[worktree] = set }
        }
        moveDraft(in: worktree, path: path, sections: sections, covering: kinds)
    }

    private func moveDraft(in worktree: InspectedWorktree, path: String, sections: [GitDiffSection], covering kinds: Set<GitDiffSection.Kind>) {
        guard let draft, draft.worktree == worktree, draft.anchor.path == path, kinds.contains(draft.anchor.section) else { return }
        var anchor = draft.anchor
        if let id = draft.noteID {
            guard let note = self[worktree].ordered.first(where: { $0.id == id }) else { return }
            anchor = note.anchor
        } else {
            let lines = sections.first { $0.kind == anchor.section }?.lines ?? []
            let positions = lines.compactMap { line in line.notePosition.flatMap { $0.side == anchor.side && line.text == draft.text ? $0.line : nil } }
            guard !positions.contains(anchor.line), let nearest = positions.min(by: { abs($0 - anchor.line) < abs($1 - anchor.line) }) else { return }
            anchor.line = nearest
        }
        guard anchor != draft.anchor else { return }
        self.draft = Draft(worktree: worktree, anchor: anchor, noteID: draft.noteID, text: draft.text, quote: draft.quote, isListed: draft.isListed)
    }

    func count(lostBy removal: Removal) -> Int {
        sets.reduce(0) { total, entry in
            switch removal {
            case .project(let id) where entry.key.projectID == id: total + entry.value.count
            case .worktree(_, let id, _) where entry.key.worktreeID == id: total + entry.value.count
            default: total
            }
        }
    }

    func prune(keeping worktrees: Set<UUID>) {
        if let draft, !worktrees.contains(draft.worktree.worktreeID) { cancelDraft() }
        guard sets.keys.contains(where: { !worktrees.contains($0.worktreeID) }) else { return }
        sets = sets.filter { worktrees.contains($0.key.worktreeID) }
    }
}
