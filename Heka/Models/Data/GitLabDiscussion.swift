import Foundation

struct GitLabDiscussion: Decodable, Sendable {
    struct Note: Decodable, Sendable {
        struct Author: Decodable, Sendable {
            let username: String
        }

        struct Position: Decodable, Sendable {
            let newPath: String?
            let oldPath: String?
            let newLine: Int?
            let oldLine: Int?
        }

        let id: Int
        let body: String
        let author: Author?
        let createdAt: String?
        let system: Bool?
        let resolvable: Bool?
        let resolved: Bool?
        let position: Position?
    }

    let id: String
    let notes: [Note]

    func reviewThread(changeRequestURL: String) -> ReviewThread? {
        let notes = notes.filter { $0.system != true }
        guard let first = notes.first else { return nil }
        let position = first.position
        let side: ReviewSide = position?.newLine == nil && position?.oldLine != nil ? .old : .new
        return ReviewThread(id: id, path: position.flatMap { $0.newPath ?? $0.oldPath },
                            line: side == .new ? position?.newLine : position?.oldLine, side: side,
                            isResolved: first.resolvable == true && first.resolved == true,
                            comments: notes.map { note in
                                ReviewComment(id: String(note.id), author: note.author?.username ?? "ghost", body: note.body,
                                              createdAt: ForgeDate.parse(note.createdAt), url: changeRequestURL + "#note_\(note.id)")
                            })
    }
}
