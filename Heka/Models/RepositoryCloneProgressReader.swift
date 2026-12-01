import Foundation

struct RepositoryCloneProgressReader: Sendable {
    private static let pendingLimit = 4096

    private var pending = ""

    mutating func read(_ data: Data) -> RepositoryCloneProgress? {
        pending += String(decoding: data, as: UTF8.self)
        var segments = pending.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        pending = String(segments.removeLast().suffix(Self.pendingLimit))
        return segments.reversed().lazy.compactMap { RepositoryCloneProgress(line: String($0)) }.first
    }
}
