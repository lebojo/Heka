import Foundation

struct DiffNoteSite: Equatable, Sendable {
    let worktree: InspectedWorktree
    let path: String
    let kind: GitDiffSection.Kind

    func anchor(for line: GitDiffLine) -> DiffNote.Anchor? {
        line.notePosition.map { DiffNote.Anchor(path: path, section: kind, side: $0.side, line: $0.line) }
    }
}
