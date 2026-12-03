import Foundation

struct RepositoryCloneProgressReader: Sendable {
    private static let pendingLimit = 4096
    private static let messageLimit = 32

    private var pending = ""
    private var messages: [String] = []

    var output: String {
        (messages + [pending]).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    mutating func read(_ data: Data) -> RepositoryCloneProgress? {
        pending += String(decoding: data, as: UTF8.self)
        var segments = pending.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        pending = String(segments.removeLast().suffix(Self.pendingLimit))
        var latest: RepositoryCloneProgress?
        for segment in segments {
            if let update = RepositoryCloneProgress(line: segment) { latest = update } else { keep(segment) }
        }
        return latest
    }

    private mutating func keep(_ line: String) {
        let message = line.trimmingCharacters(in: .whitespaces)
        guard !message.isEmpty else { return }
        messages.append(message)
        if messages.count > Self.messageLimit { messages.removeFirst(messages.count - Self.messageLimit) }
    }
}
