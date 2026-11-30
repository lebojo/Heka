import Foundation

struct RuntimeSlashInvocation: Equatable, Sendable {
    let name: String
    let arguments: String

    init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return nil }
        let body = trimmed.dropFirst()
        let name = body.prefix { !$0.isWhitespace }
        guard !name.isEmpty else { return nil }
        self.name = String(name)
        arguments = body.dropFirst(name.count).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
