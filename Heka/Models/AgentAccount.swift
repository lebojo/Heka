import Foundation

struct AgentAccount: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let agent: ConversationAgent
    var name: String
    let directory: String
}

struct AgentAccountFile: Codable, Equatable, Sendable {
    var accounts: [AgentAccount] = []
    var active: [String: UUID] = [:]
}

enum AgentAccountRules {
    static let maximumNameLength = 40

    static func validatedName(_ raw: String, for agent: ConversationAgent, among accounts: [AgentAccount]) throws -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw AgentAccountError(message: String(localized: "Give the account a name.")) }
        guard name.count <= maximumNameLength else {
            throw AgentAccountError(message: String(localized: "Account names are limited to \(maximumNameLength) characters."))
        }
        guard !name.contains(where: \.isNewline) else { throw AgentAccountError(message: String(localized: "An account name fits on one line.")) }
        guard !accounts.contains(where: { $0.agent == agent && $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) else {
            throw AgentAccountError(message: String(localized: "\(agent.title) already has an account named “\(name)”. Choose another name."))
        }
        return name
    }

    static func folderName(for name: String, id: UUID) -> String {
        let slug = String(name.lowercased().unicodeScalars.map { $0.isASCII && (CharacterSet.alphanumerics.contains($0)) ? Character($0) : "-" })
        let trimmed = slug.split(separator: "-", omittingEmptySubsequences: true).joined(separator: "-")
        return (trimmed.isEmpty ? "account" : String(trimmed.prefix(24))) + "-" + id.uuidString.prefix(8).lowercased()
    }

    static func isInside(_ path: String, root: URL) -> Bool {
        let resolved = URL(fileURLWithPath: path).standardizedFileURL.path
        return resolved.hasPrefix(root.standardizedFileURL.path + "/")
    }

    static func decode(_ data: Data, root: URL) throws -> (file: AgentAccountFile, ignored: Int) {
        var file = try JSONDecoder().decode(AgentAccountFile.self, from: data)
        let valid = file.accounts.filter { $0.agent.accountVariable != nil && isInside($0.directory, root: root) }
        let ignored = file.accounts.count - valid.count
        file.accounts = valid
        file.active = file.active.filter { key, id in valid.contains { $0.id == id && $0.agent.rawValue == key } }
        return (file, ignored)
    }
}

struct AgentAccountError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
