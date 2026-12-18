import Foundation

struct CustomAgentForm: Equatable, Sendable {
    enum Failure: Error, Equatable, LocalizedError {
        case missingName
        case nameTaken
        case missingCommand
        case unbalancedQuotes(String)
        case sharedLauncher(String)
        case executableTaken(String)
        case unsafeWord
        case missingPlaceholder

        var errorDescription: String? {
            switch self {
            case .missingName: String(localized: "Give the agent a name.")
            case .nameTaken: String(localized: "Another custom agent already has this name. Pick a different name.")
            case .missingCommand: String(localized: "Enter the command that starts the agent, for example my-agent --verbose.")
            case .unbalancedQuotes(let field): String(localized: "A quote is not closed in “\(field)”. Close it or remove it.")
            case .sharedLauncher(let name):
                String(localized: "“\(name)” runs many programs, so Heka couldn’t tell which agent is running. Use the agent’s own executable.")
            case .executableTaken(let name): String(localized: "Another custom agent already starts with “\(name)”. Edit that one instead.")
            case .unsafeWord: String(localized: "The commands can’t contain control characters or words longer than 1,024 bytes.")
            case .missingPlaceholder:
                String(localized: "The command with a prompt must contain \(AgentDefinition.promptPlaceholder) exactly once, where the prompt goes.")
            }
        }
    }

    var id = AgentDefinition.customPrefix + UUID().uuidString
    var name = ""
    var command = ""
    var resumeCommand = ""
    var promptCommand = ""

    init() {}

    init(editing definition: AgentDefinition) {
        id = definition.id
        name = definition.name
        command = ShellWords.line(definition.command, expandingHome: true)
        resumeCommand = definition.resumeCommand.map { ShellWords.line($0, expandingHome: true) } ?? ""
        promptCommand = definition.promptCommand.map {
            ShellWords.line($0, expandingHome: true).replacingOccurrences(of: #"(?<!\S)'([^'\s\\"]*\{prompt\}[^'\s\\"]*)'(?!\S)"#, with: "$1", options: .regularExpression)
        } ?? ""
    }

    func definition(among others: [AgentDefinition]) throws -> AgentDefinition {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw Failure.missingName }
        let others = others.filter { $0.id != id }
        guard !others.contains(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else { throw Failure.nameTaken }
        guard let launch = try words(command, field: String(localized: "Command")), !launch.isEmpty else { throw Failure.missingCommand }
        let executable = AgentDefinition.executableName(of: launch[0])
        guard !AgentDefinition.sharedLaunchers.contains(executable) else { throw Failure.sharedLauncher(executable) }
        guard !others.contains(where: { $0.executables == [executable] }) else { throw Failure.executableTaken(executable) }
        let resume = try words(resumeCommand, field: String(localized: "Command to resume"))
        let prompt = try words(promptCommand, field: String(localized: "Command with a prompt"))
        if let prompt, !AgentDefinition.hasOnePlaceholder(prompt) { throw Failure.missingPlaceholder }
        let definition = AgentDefinition(id: id, name: String(name.prefix(GenericAgent.maximumNameLength)), executables: [executable], command: launch,
                                         resumeCommand: resume, promptCommand: prompt)
        guard definition.isUsableCustomAgent else { throw Failure.unsafeWord }
        return definition
    }

    private func words(_ line: String, field: String) throws -> [String]? {
        guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        guard let words = ShellWords.split(line) else { throw Failure.unbalancedQuotes(field) }
        return words
    }
}
