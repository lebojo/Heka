import Foundation

struct GitHubReviewThreads: Decodable, Sendable {
    struct Thread: Decodable, Sendable {
        let id: String
        let isResolved: Bool?
        let isOutdated: Bool?
        let path: String?
        let line: Int?
        let originalLine: Int?
        let diffSide: String?
        let comments: Connection<Comment>
    }

    struct Comment: Decodable, Sendable {
        struct Author: Decodable, Sendable {
            let login: String
        }

        let id: String
        let author: Author?
        let body: String
        let createdAt: String?
        let url: String?
    }

    struct Connection<Node: Decodable & Sendable>: Decodable, Sendable {
        let nodes: [Node?]
    }

    private struct Response: Decodable {
        struct Repository: Decodable {
            struct PullRequest: Decodable {
                let reviewThreads: Connection<Thread>
            }

            let pullRequest: PullRequest?
        }

        struct Payload: Decodable {
            let repository: Repository?
        }

        let data: Payload?
    }

    static let query = """
    query($owner: String!, $name: String!, $number: Int!) { repository(owner: $owner, name: $name) { pullRequest(number: $number) { \
    reviewThreads(first: 100) { nodes { id isResolved isOutdated path line originalLine diffSide \
    comments(first: 50) { nodes { id author { login } body createdAt url } } } } } } }
    """

    static let replyMutation = """
    mutation($thread: ID!, $body: String!) { addPullRequestReviewThreadReply(input: {pullRequestReviewThreadId: $thread, body: $body}) { comment { id } } }
    """

    let threads: [ReviewThread]

    init(from decoder: any Decoder) throws {
        let response = try Response(from: decoder)
        let nodes = response.data?.repository?.pullRequest?.reviewThreads.nodes ?? []
        threads = nodes.compactMap { $0?.reviewThread }
    }
}

private extension GitHubReviewThreads.Thread {
    var reviewThread: ReviewThread {
        ReviewThread(id: id, path: path, line: line ?? originalLine, side: diffSide == "LEFT" ? .old : .new,
                     isResolved: isResolved == true, isOutdated: isOutdated == true,
                     comments: comments.nodes.compactMap { $0?.reviewComment })
    }
}

private extension GitHubReviewThreads.Comment {
    var reviewComment: ReviewComment {
        ReviewComment(id: id, author: author?.login ?? "ghost", body: body, createdAt: ForgeDate.parse(createdAt), url: url)
    }
}
