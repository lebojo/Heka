import Foundation

enum RemoteActionPolicy {
    static let maximumPaths = 10_000
    static let maximumTitleBytes = 1_024
    static let maximumMessageBytes = 65_536
    static let maximumReplyBytes = 65_536
    static let maximumPromptBytes = 262_144
    static let maximumThreads = 200

    static func validate(_ action: GitAction, against local: LocalGitSnapshot) throws {
        switch action {
        case .stage(let paths):
            try validate(paths, in: local.changes.filter(\.isUnstaged))
        case .unstage(let paths):
            try validate(paths, in: local.changes.filter(\.isStaged))
        case .stageAll, .unstageAll:
            break
        case .commit(let title, let message):
            guard !title.isEmpty, title.utf8.count <= maximumTitleBytes, !title.contains(where: \.isNewline) else {
                throw invalid(String(localized: "The commit title must be a single line of at most 1,024 bytes."))
            }
            guard message.utf8.count <= maximumMessageBytes else { throw invalid(String(localized: "The commit description is too long.")) }
            guard local.hasStagedChanges else { throw invalid(String(localized: "There are no staged changes to commit on the Mac.")) }
        case .push, .pushUpstream, .publish, .republish:
            try validatePush(action, against: local)
        }
    }

    static func validateReply(_ body: String, thread: String) throws {
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, body.utf8.count <= maximumReplyBytes,
              !thread.isEmpty, thread.utf8.count <= 1_024 else {
            throw invalid(String(localized: "The reply is empty or too long."))
        }
    }

    static func validatePrompt(_ prompt: String) throws {
        guard !prompt.isEmpty, prompt.utf8.count <= maximumPromptBytes else { throw invalid(String(localized: "The request is empty or too long.")) }
    }

    static func validate(_ action: RemoteAgentAction) throws {
        switch action {
        case .commit:
            break
        case .changeRequest(let baseBranch):
            guard !baseBranch.isEmpty, baseBranch.utf8.count <= RemoteAgentAction.maximumBranchBytes, !baseBranch.hasPrefix("-"),
                  !baseBranch.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
                throw invalid(String(localized: "The base branch name is not valid."))
            }
        case .reviewFix(let prompt, let agent):
            guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, prompt.utf8.count <= maximumPromptBytes else {
                throw invalid(String(localized: "The prompt is empty or too long."))
            }
            guard (agent?.utf8.count ?? 0) <= RemoteAgentAction.maximumAgentIDBytes else { throw invalid(String(localized: "The agent is not valid.")) }
        }
    }

    static func validateThreads(_ threads: [String]) throws {
        guard !threads.isEmpty, threads.count <= maximumThreads, Set(threads).count == threads.count,
              threads.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 1_024 }) else {
            throw invalid(String(localized: "Select between 1 and 200 review threads."))
        }
    }

    private static func validate(_ paths: [String], in changes: [GitChange]) throws {
        guard !paths.isEmpty, paths.count <= maximumPaths else { throw invalid(String(localized: "Choose between 1 and 10,000 files.")) }
        let known = Set(changes.flatMap(\.paths))
        guard paths.allSatisfy(known.contains) else {
            throw invalid(String(localized: "Some of these files no longer have changes on the Mac. The list will refresh."))
        }
    }

    private static func validatePush(_ action: GitAction, against local: LocalGitSnapshot) throws {
        if action == local.push || action == local.republish { return }
        if local.tracking?.goneUpstream != nil, local.republish != action {
            throw invalid(String(localized: "The remote branch was deleted. Use Publish Again."))
        }
        throw invalid(String(localized: "This branch can’t be pushed this way anymore. The Git state will refresh."))
    }

    private static func invalid(_ message: String) -> RemoteError {
        RemoteError(message: message)
    }
}
