import Foundation

enum SSHShell {
    private static let safe = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-./=:@%+,")

    static func quote(_ word: String) -> String {
        if !word.isEmpty, word.allSatisfy(safe.contains) { return word }
        return "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func line(_ words: [String]) -> String {
        words.map(quote).joined(separator: " ")
    }

    static func script(_ body: String) -> String {
        line(["sh", "-c", body])
    }
}

enum SSHDestination {
    static let maximumLength = 255
    private static let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-@:[]%+")

    enum Problem: Equatable, Sendable {
        case empty
        case tooLong
        case startsWithDash
        case invalidCharacter(Character)
        case invalidPort

        var message: String {
            switch self {
            case .empty: String(localized: "Enter a host, a user@host or a Host alias from ~/.ssh/config.")
            case .tooLong: String(localized: "The host name is too long.")
            case .startsWithDash: String(localized: "A host name can’t start with “-”.")
            case .invalidCharacter(let character): String(localized: "The host name can’t contain “\(String(character))”.")
            case .invalidPort: String(localized: "The port must be a number from 1 to 65535.")
            }
        }
    }

    static func problem(destination: String, port: Int?) -> Problem? {
        let value = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return .empty }
        guard value.count <= maximumLength else { return .tooLong }
        guard !value.hasPrefix("-") else { return .startsWithDash }
        if let bad = value.first(where: { !allowed.contains($0) }) { return .invalidCharacter(bad) }
        if let port, !(1...65_535).contains(port) { return .invalidPort }
        return nil
    }

    static func host(of destination: String) -> String {
        destination.split(separator: "@", omittingEmptySubsequences: false).last.map(String.init) ?? destination
    }
}

enum SSHRemotePath {
    static let maximumLength = 4096

    static func normalized(_ path: String) -> String? {
        guard path.hasPrefix("/"), path.utf8.count <= maximumLength,
              !path.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
        var components: [Substring] = []
        for component in path.split(separator: "/", omittingEmptySubsequences: true) {
            switch component {
            case ".": continue
            case "..": if !components.isEmpty { components.removeLast() }
            default: components.append(component)
            }
        }
        return "/" + components.joined(separator: "/")
    }

    static func isInside(_ path: String, _ folder: String) -> Bool {
        guard let path = normalized(path), let folder = normalized(folder) else { return false }
        return path == folder || path.hasPrefix(folder == "/" ? "/" : folder + "/")
    }
}
