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
            let headSha: String?

            func isOutdated(comparedWith head: String) -> Bool {
                guard let headSha, !head.isEmpty else { return false }
                return headSha != head
            }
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

    func reviewThread(of request: ChangeRequest) -> ReviewThread? {
        let notes = notes.filter { $0.system != true }
        guard let first = notes.first else { return nil }
        let position = first.position
        let side: ReviewSide = position?.newLine == nil && position?.oldLine != nil ? .old : .new
        let changeRequestURL = request.url
        return ReviewThread(id: id, path: position.flatMap { $0.newPath ?? $0.oldPath },
                            line: side == .new ? position?.newLine : position?.oldLine, side: side,
                            isResolved: first.resolvable == true && first.resolved == true,
                            isOutdated: position?.isOutdated(comparedWith: request.headRefOid) == true,
                            comments: notes.map { note in
                                ReviewComment(id: String(note.id), author: note.author?.username ?? "ghost", body: note.body,
                                              createdAt: ForgeDate.parse(note.createdAt), url: changeRequestURL + "#note_\(note.id)")
                            })
    }
}
