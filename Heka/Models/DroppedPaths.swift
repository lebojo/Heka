import Foundation

struct DroppedPaths: Equatable, Sendable {
    let text: String
    let unreachable: [String]
    let unsafe: [String]

    var notice: String? {
        let messages = [
            unreachable.isEmpty ? nil : String(localized: "Not reachable from this environment: \(unreachable.formatted(.list(type: .and))). Move these items into the environment’s home or a shared volume, then drop them again."),
            unsafe.isEmpty ? nil : String(localized: "Not inserted because the name contains control characters: \(unsafe.formatted(.list(type: .and))). Rename these items, then drop them again.")
        ].compactMap { $0 }
        return messages.isEmpty ? nil : messages.joined(separator: "\n")
    }

    func appended(to existing: String) -> String {
        guard !text.isEmpty else { return existing }
        return (existing.isEmpty || existing.last?.isWhitespace == true ? existing : existing + " ") + text
    }

    static func mentions(of files: [URL], worktree: String, pathMap: EnvironmentPathMap, prefix: String) -> DroppedPaths {
        make(files, pathMap: pathMap) { mention(relative($0, to: worktree, pathMap: pathMap), prefix: prefix) }
    }

    static func shellArguments(for files: [URL], pathMap: EnvironmentPathMap) -> DroppedPaths {
        make(files, pathMap: pathMap) { shellQuoted($0) }
    }

    static func mention(_ path: String, prefix: String) -> String {
        guard path.contains(where: { $0.isWhitespace || "\"'\\`$()[]{}<>|&;*?!#".contains($0) }) else { return prefix + path }
        return prefix + "\"" + path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    static func shellQuoted(_ path: String) -> String {
        guard path.isEmpty || path.hasPrefix("-") || path.hasPrefix("~")
                || path.contains(where: { !($0.isLetter || $0.isNumber || "-_./=:@%+,".contains($0)) }) else { return path }
        return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func relative(_ path: String, to worktree: String, pathMap: EnvironmentPathMap) -> String {
        guard let root = pathMap.containerPath(forHost: worktree), path != root, path.hasPrefix(root == "/" ? root : root + "/") else { return path }
        return String(path.dropFirst(root == "/" ? 1 : root.count + 1))
    }

    private static func make(_ files: [URL], pathMap: EnvironmentPathMap, _ format: (String) -> String) -> DroppedPaths {
        var words: [String] = [], unreachable: [String] = [], unsafe: [String] = []
        for file in files where file.isFileURL {
            let name = String(file.lastPathComponent.unicodeScalars.filter { !$0.properties.generalCategory.isControl })
            if file.path.unicodeScalars.contains(where: \.properties.generalCategory.isControl) { unsafe.append(name) }
            else if let path = pathMap.containerPath(forHost: file.path) { words.append(format(path)) }
            else { unreachable.append(name) }
        }
        return DroppedPaths(text: words.isEmpty ? "" : words.joined(separator: " ") + " ", unreachable: unreachable, unsafe: unsafe)
    }
}

private extension Unicode.GeneralCategory {
    var isControl: Bool { self == .control || self == .format || self == .lineSeparator || self == .paragraphSeparator }
}
