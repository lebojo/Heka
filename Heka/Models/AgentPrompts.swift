import Foundation

struct AgentPrompts: Codable, Hashable, Sendable {
    static let defaultCommit = """
    Please create commits for the uncommitted changes in this repository (staged, unstaged and untracked files). \
    Group related changes into small, coherent commits and write each message in the same style as the existing \
    history (read `git log` first). Do not push.
    """
    static let defaultChangeRequest = """
    Please open a pull request (or merge request on GitLab) for the current branch against its base branch. \
    Read the commits and the diff, then write a clear title and a description that follows the conventions of \
    this repository. Push the branch first if it has no upstream. Use `gh` for GitHub or `glab` for GitLab.
    """
    static let defaultReviewFix = """
    Fix the following review comments. Use multiple agents in parallel where the changes are independent. \
    Read each comment with its file and line, check whether it still applies, make the change in the style of the \
    surrounding code, then run the relevant tests. Commit the fixes, but do not push and do not reply to the comments.
    """
    static let defaultStartWork = """
    Please work on the task below in this worktree. Read it carefully and explore the relevant code first, then implement it \
    in the style of the surrounding code and run the relevant tests. Create small, coherent commits, but do not push. \
    If the task is unclear or you are blocked, stop and ask.
    """
    static let defaultDiffNotes = """
    Address the following notes I left while reviewing the local diff of this repository. Each note names its file \
    and line, quotes the diff lines it is about and ends with my comment. Read the surrounding code, make the change \
    in the style of the existing code, then run the relevant tests. Do not commit and do not push: I will review the result.
    """
    static let defaultCheckFix = """
    Fix the following failing checks of this branch. Each one comes with its name, workflow, commit, URL and the end \
    of its failing log when it could be fetched. Find the root cause in the code of this repository, reproduce the \
    failure locally when you can, fix it and run the relevant tests. Commit the fix, but do not push.
    """

    var commit = Self.defaultCommit
    var changeRequest = Self.defaultChangeRequest
    var reviewFix = Self.defaultReviewFix
    var startWork = Self.defaultStartWork
    var diffNotes = Self.defaultDiffNotes
    var checkFix = Self.defaultCheckFix

    init() {}

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        commit = try container.decodeIfPresent(String.self, forKey: .commit) ?? Self.defaultCommit
        changeRequest = try container.decodeIfPresent(String.self, forKey: .changeRequest) ?? Self.defaultChangeRequest
        reviewFix = try container.decodeIfPresent(String.self, forKey: .reviewFix) ?? Self.defaultReviewFix
        startWork = try container.decodeIfPresent(String.self, forKey: .startWork) ?? Self.defaultStartWork
        diffNotes = try container.decodeIfPresent(String.self, forKey: .diffNotes) ?? Self.defaultDiffNotes
        checkFix = try container.decodeIfPresent(String.self, forKey: .checkFix) ?? Self.defaultCheckFix
    }
}
