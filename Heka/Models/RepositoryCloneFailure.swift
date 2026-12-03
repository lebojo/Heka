import Foundation

enum RepositoryCloneFailure: LocalizedError, Equatable, Sendable {
    case invalidSource
    case invalidName
    case missingParent(String)
    case destinationExists(name: String, parent: String)
    case authentication(String)
    case repositoryNotFound(String)
    case unreachable(String)
    case checkoutFailed(path: String, details: String)
    case git(String)

    private static let checkoutMarker = "clone succeeded, but checkout failed"

    private static let authenticationMarkers = ["authentication failed", "could not read username", "could not read password",
                                                "terminal prompts disabled", "permission denied (", "host key verification failed",
                                                "returned error: 401", "returned error: 403", "invalid username or password"]
    private static let notFoundMarkers = ["repository not found", "does not appear to be a git repository", "does not exist",
                                          "returned error: 404", "' not found"]
    private static let unreachableMarkers = ["could not resolve host", "could not resolve hostname", "failed to connect",
                                             "connection refused", "connection timed out", "operation timed out", "network is unreachable",
                                             "no route to host", "ssl certificate problem"]

    var errorDescription: String? {
        switch self {
        case .invalidSource:
            String(localized: "Enter a Git URL, for example https://github.com/owner/repository.git or git@github.com:owner/repository.git, or the path of a local repository.")
        case .invalidName:
            String(localized: "Enter a folder name without “/”.")
        case .missingParent(let path):
            String(localized: "The destination folder no longer exists: \(path)")
        case .destinationExists(let name, let parent):
            String(localized: "“\(name)” already exists in \(parent) and isn’t empty. Choose another name or folder.")
        case .authentication(let details):
            Self.describe(String(localized: "Git couldn’t sign in to the server. Check that you have access to this repository and that your SSH key or credentials work with git in Terminal."), details)
        case .repositoryNotFound(let details):
            Self.describe(String(localized: "No repository was found at this address, or you don’t have access to it."), details)
        case .unreachable(let details):
            Self.describe(String(localized: "Couldn’t reach the server. Check the address and your connection."), details)
        case .checkoutFailed(let path, let details):
            Self.describe(String(localized: "Git downloaded the repository to \(path) but couldn’t check out its files, so the folder was kept. This often happens when the repository uses Git LFS and git-lfs isn’t installed. Run git status in that folder to see what’s missing, then git restore --source=HEAD :/ to finish the checkout."), details)
        case .git(let details):
            Self.describe(String(localized: "The clone failed."), details)
        }
    }

    var keepsClone: Bool {
        if case .checkoutFailed = self { true } else { false }
    }

    init(gitOutput output: String, destination: String) {
        let lines = output.split(whereSeparator: \.isNewline)
        let details = Self.details(in: output)
        let lowered = details.lowercased()
        if let marker = lines.firstIndex(where: { $0.lowercased().contains(Self.checkoutMarker) }) {
            self = .checkoutFailed(path: destination, details: Self.details(in: lines[..<marker].joined(separator: "\n")))
        } else if Self.authenticationMarkers.contains(where: lowered.contains) {
            self = .authentication(details)
        } else if Self.unreachableMarkers.contains(where: lowered.contains) {
            self = .unreachable(details)
        } else if Self.notFoundMarkers.contains(where: lowered.contains) {
            self = .repositoryNotFound(details)
        } else {
            self = .git(details)
        }
    }

    static func details(in output: String) -> String {
        let lines = output.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("Cloning into") && RepositoryCloneProgress(line: $0) == nil && !isTransferSummary($0) }
        return lines.suffix(6).joined(separator: "\n")
    }

    private static func isTransferSummary(_ line: String) -> Bool {
        let text = line.hasPrefix("remote: ") ? String(line.dropFirst(8)) : line
        if text == "done." { return true }
        if text.hasPrefix("Total "), text.dropFirst(6).first?.isNumber == true { return true }
        guard let match = text.wholeMatch(of: #/([A-Za-z ]+?):\s+\d+, done\./#) else { return false }
        return RepositoryCloneProgress.Phase(label: String(match.output.1)) != nil
    }

    private static func describe(_ summary: String, _ details: String) -> String {
        details.isEmpty ? summary : summary + "\n\n" + details
    }
}
