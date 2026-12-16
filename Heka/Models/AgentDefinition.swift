import Foundation

struct AgentDefinition: Codable, Hashable, Identifiable, Sendable {
    static let promptPlaceholder = "{prompt}"
    static let customPrefix = "custom."
    static let sharedLaunchers: Set<String> = [
        "sh", "bash", "zsh", "fish", "dash", "ksh", "tcsh", "csh", "nu", "pwsh", "env", "sudo", "exec", "command", "nohup", "time",
        "node", "bun", "bunx", "deno", "npx", "pnpm", "yarn", "npm", "uv", "uvx", "pipx", "python", "python3", "ruby", "java", "docker",
    ]

    var id: String
    var name: String
    var executables: [String]
    var command: [String]
    var subcommand: String? = nil
    var resumeCommand: [String]? = nil
    var promptCommand: [String]? = nil
    var approvalPrompts: [String] = []
    var website: String? = nil

    var reference: GenericAgent { GenericAgent(id: id, name: name) }
    var isCustom: Bool { id.hasPrefix(Self.customPrefix) }
    var launcher: String { command.first ?? "" }

    var acceptsPrompt: Bool { promptCommand != nil }

    func promptCommand(_ prompt: String) -> [String]? {
        guard let words: [String] = promptCommand else { return nil }
        return Self.expandingHome(words.map { $0.replacingOccurrences(of: Self.promptPlaceholder, with: prompt) })
    }

    var launchCommand: [String] { Self.expandingHome(command) }

    static func expandingHome(_ words: [String]) -> [String] {
        guard let first = words.first, first.hasPrefix("~/") else { return words }
        return [AgentLookup.name(of: first)] + words.dropFirst()
    }

    static func restored(_ saved: AgentDefinition) -> AgentDefinition? {
        let current = saved.isCustom ? (saved.isUsableCustomAgent ? saved : nil) : AgentCatalog.definition(id: saved.id)
        return current?.acceptsPrompt == true ? current : nil
    }

    static func hasOnePlaceholder(_ words: [String]) -> Bool {
        words.reduce(0) { $0 + $1.components(separatedBy: promptPlaceholder).count - 1 } == 1
    }

    static func executableName(of launcher: String) -> String {
        launcher.split(separator: "/").last.map(String.init) ?? launcher
    }

    var isUsableCustomAgent: Bool {
        isCustom && id.utf8.count <= GenericAgent.maximumIDLength && !name.isEmpty && !command.isEmpty
            && executables == [Self.executableName(of: launcher)] && !Self.sharedLaunchers.contains(executables[0])
            && (command + (resumeCommand ?? []) + (promptCommand ?? [])).allSatisfy(Self.isSafeWord)
            && resumeCommand?.isEmpty != true && promptCommand.map(Self.hasOnePlaceholder) != false && subcommand == nil
    }

    static func isSafeWord(_ word: String) -> Bool {
        word.utf8.count <= 1_024 && !word.unicodeScalars.contains { $0.properties.generalCategory == .control }
    }
}

enum ShellWords {
    static func split(_ line: String) -> [String]? {
        var words: [String] = []
        var current = ""
        var hasWord = false
        var quote: Character?
        var escapes = false
        for character in line {
            if escapes {
                if quote == "\"", !"$`\"\\".contains(character) { current.append("\\") }
                current.append(character)
                escapes = false
            } else if let open = quote {
                if character == open { quote = nil }
                else if character == "\\", open == "\"" { escapes = true }
                else { current.append(character) }
            } else if character == "'" || character == "\"" {
                quote = character
                hasWord = true
            } else if character == "\\" {
                escapes = true
                hasWord = true
            } else if character.isWhitespace {
                if hasWord || !current.isEmpty { words.append(current) }
                current = ""
                hasWord = false
            } else {
                current.append(character)
            }
        }
        guard quote == nil, !escapes else { return nil }
        if hasWord || !current.isEmpty { words.append(current) }
        return words
    }

    static func quoted(_ word: String) -> String {
        let plain = !word.isEmpty && word.unicodeScalars.allSatisfy {
            $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "-_./=:@+,".unicodeScalars.contains($0))
        }
        return plain ? word : "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func line(_ words: [String], expandingHome: Bool = false) -> String {
        guard expandingHome, let first = words.first else { return words.map(quoted).joined(separator: " ") }
        return ([launcher(first)] + words.dropFirst().map(quoted)).joined(separator: " ")
    }

    static func launcher(_ word: String) -> String {
        word.hasPrefix("~/") ? "~/" + quoted(String(word.dropFirst(2))) : quoted(word)
    }
}
