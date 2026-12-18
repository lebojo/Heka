import Foundation

struct ContainerVersion: Comparable, Hashable, Sendable, CustomStringConvertible {
    let major: Int
    let minor: Int
    let patch: Int

    init(major: Int, minor: Int, patch: Int = 0) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    init?(_ text: String) {
        guard let match = text.firstMatch(of: /(\d+)\.(\d+)(?:\.(\d+))?/),
              let major = Int(match.1), let minor = Int(match.2) else { return nil }
        self.init(major: major, minor: minor, patch: match.3.flatMap { Int($0) } ?? 0)
    }

    var description: String { "\(major).\(minor).\(patch)" }

    static func < (lhs: ContainerVersion, rhs: ContainerVersion) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
}

enum ContainerServiceStatus: Equatable, Sendable {
    case running, stopped
}

struct ContainerSummary: Equatable, Sendable {
    var name: String
    var state: String
    var isRunning: Bool
    var ipv4Address: String?
    var image: String? = nil
    var labels: [String: String] = [:]
}

struct ContainerMount: Equatable, Hashable, Sendable {
    var source: String
    var target: String
    var readOnly = false
}

struct ContainerCreation: Equatable, Sendable {
    static let idleCommand = ["/bin/sh", "-c", "trap 'exit 0' TERM INT HUP; while :; do sleep 3600 & wait $!; done"]

    var name: String
    var image: String
    var mounts: [ContainerMount] = []
    var cpus: Int? = nil
    var memory: String? = nil
    var environment: [String: String] = [:]
    var forwardsSSHAgent = false
    var network: String? = nil
    var labels: [String: String] = [:]
    var command = ContainerCreation.idleCommand
}

struct ContainerExec: Equatable, Sendable {
    struct Variable: Equatable, Hashable, Sendable {
        let name: String
        let value: String
    }

    var container: String
    var command: [String]
    var user: String? = nil
    var workingDirectory: String? = nil
    var environment: [Variable] = []
    var interactive = false
    var tty = false
}

enum ContainerEngineError: LocalizedError, Equatable {
    case invalidArgument(String)
    case commandFailed(command: String, exitCode: Int32?, detail: String)
    case invalidOutput(command: String, detail: String)
    case notFound(String)

    static let detailLimit = 2_000

    var errorDescription: String? {
        switch self {
        case .invalidArgument(let detail):
            String(localized: "Heka refused to run the container command: \(detail)")
        case .commandFailed(let command, let exitCode, let detail):
            Self.failure(command: command, exitCode: exitCode, detail: String(detail.suffix(Self.detailLimit)))
        case .invalidOutput(let command, let detail):
            String(localized: "Couldn’t read the output of “container \(command)”: \(detail)")
        case .notFound(let name):
            String(localized: "The container \(name) doesn’t exist.")
        }
    }

    private static func failure(command: String, exitCode: Int32?, detail: String) -> String {
        let trimmed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty else { return String(localized: "“container \(command)” failed: \(trimmed)") }
        guard let exitCode else { return String(localized: "“container \(command)” failed.") }
        return String(localized: "“container \(command)” failed (exit code \(Int(exitCode))).")
    }
}

protocol ContainerEngine: Sendable {
    var executable: URL { get }
    func version() async throws -> ContainerVersion
    func serviceStatus() async throws -> ContainerServiceStatus
    func list() async throws -> [ContainerSummary]
    func inspect(_ name: String) async throws -> ContainerSummary?
    func imageExists(_ reference: String) async throws -> Bool
    func pull(_ reference: String, progress: @escaping @Sendable (String) -> Void) async throws
    func create(_ creation: ContainerCreation) async throws
    func start(_ name: String) async throws
    func stop(_ name: String, timeout: TimeInterval) async throws
    func delete(_ name: String, force: Bool) async throws
    func run(_ exec: ContainerExec, timeout: TimeInterval) async throws -> Data
    func run(_ exec: ContainerExec, timeout: TimeInterval, limit: Int, overflow: CommandRunner.OutputOverflow) async throws -> CommandRunner.Output
    func execArguments(_ exec: ContainerExec) throws -> [String]
    func createNetwork(_ name: String) async throws
    func deleteNetwork(_ name: String) async throws
}

extension ContainerEngine {
    func run(_ exec: ContainerExec, timeout: TimeInterval, limit: Int, overflow: CommandRunner.OutputOverflow) async throws -> CommandRunner.Output {
        let data = try await run(exec, timeout: timeout)
        guard data.count <= limit || overflow != .stop else {
            throw ReadCommandError(message: String(localized: "The output exceeds the display limit. Open this content in your editor."))
        }
        return CommandRunner.Output(data: Data(overflow == .tail ? data.suffix(limit) : data.prefix(limit)), isTruncated: data.count > limit)
    }

    func execArguments(_ exec: ContainerExec) throws -> [String] {
        try ContainerArguments.exec(exec)
    }

    func execCommandLine(_ exec: ContainerExec) throws -> [String] {
        [executable.path] + (try execArguments(exec))
    }
}

enum ContainerArguments {
    static let cliVersion = ["--version"]
    static let systemVersion = ["system", "version", "--format", "json"]
    static let systemStatus = ["system", "status", "--format", "json"]
    static let plainSystemStatus = ["system", "status"]
    static let systemStart = ["system", "start"]
    static let list = ["list", "--all", "--format", "json"]

    static func inspect(_ name: String) throws -> [String] {
        ["inspect", try validName(name)]
    }

    static func imageInspect(_ reference: String) throws -> [String] {
        ["image", "inspect", try validImage(reference)]
    }

    static func pull(_ reference: String) throws -> [String] {
        ["image", "pull", try validImage(reference)]
    }

    static func create(_ creation: ContainerCreation) throws -> [String] {
        guard !creation.command.isEmpty else { throw ContainerEngineError.invalidArgument(String(localized: "The command to run is empty.")) }
        var arguments = ["create", "--name", try validName(creation.name)]
        if let cpus = creation.cpus {
            guard cpus > 0 else { throw ContainerEngineError.invalidArgument(String(localized: "The number of CPUs must be at least 1.")) }
            arguments += ["--cpus", String(cpus)]
        }
        if let memory = creation.memory { arguments += ["--memory", try validMemory(memory)] }
        for (name, value) in creation.environment.sorted(by: { $0.key < $1.key }) {
            arguments += ["-e", try variable(name, value)]
        }
        if creation.forwardsSSHAgent { arguments.append("--ssh") }
        if let network = creation.network { arguments += ["--network", try validName(network)] }
        for (key, value) in creation.labels.sorted(by: { $0.key < $1.key }) {
            arguments += ["--label", try label(key, value)]
        }
        for mount in creation.mounts { arguments += ["--mount", try self.mount(mount)] }
        return arguments + [try validImage(creation.image)] + (try validCommand(creation.command))
    }

    static func start(_ name: String) throws -> [String] {
        ["start", try validName(name)]
    }

    static func stop(_ name: String, timeout: TimeInterval) throws -> [String] {
        ["stop", "--time", String(max(0, Int(timeout.rounded(.up)))), try validName(name)]
    }

    static func delete(_ name: String, force: Bool) throws -> [String] {
        ["delete"] + (force ? ["--force"] : []) + [try validName(name)]
    }

    static func exec(_ exec: ContainerExec) throws -> [String] {
        guard !exec.command.isEmpty else { throw ContainerEngineError.invalidArgument(String(localized: "The command to run is empty.")) }
        var arguments = ["exec"]
        if exec.interactive { arguments.append("-i") }
        if exec.tty { arguments.append("-t") }
        if let user = exec.user { arguments += ["-u", try validUser(user)] }
        if let directory = exec.workingDirectory { arguments += ["-w", try absolutePath(directory)] }
        for variable in exec.environment { arguments += ["-e", try self.variable(variable.name, variable.value)] }
        return arguments + [try validName(exec.container)] + (try validCommand(exec.command))
    }

    static func createNetwork(_ name: String) throws -> [String] {
        ["network", "create", try validName(name)]
    }

    static func deleteNetwork(_ name: String) throws -> [String] {
        ["network", "delete", try validName(name)]
    }

    static func mount(_ mount: ContainerMount) throws -> String {
        let source = try mountPath(mount.source)
        let target = try mountPath(mount.target)
        return "type=bind,source=\(source),target=\(target)" + (mount.readOnly ? ",readonly" : "")
    }

    static func isValidName(_ name: String) -> Bool {
        name.count <= 128 && name.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9_.\-]*/) != nil
    }

    static func isValidImage(_ reference: String) -> Bool {
        !reference.isEmpty && reference.count <= 512 && !reference.hasPrefix("-")
            && !reference.unicodeScalars.contains { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) }
    }

    static func isValidVariableName(_ name: String) -> Bool {
        name.wholeMatch(of: /[A-Za-z_][A-Za-z0-9_]*/) != nil
    }

    private static func validName(_ name: String) throws -> String {
        guard isValidName(name) else { throw ContainerEngineError.invalidArgument(String(localized: "Invalid container name: \(name)")) }
        return name
    }

    private static func validImage(_ reference: String) throws -> String {
        guard isValidImage(reference) else { throw ContainerEngineError.invalidArgument(String(localized: "Invalid image reference: \(reference)")) }
        return reference
    }

    private static func validMemory(_ memory: String) throws -> String {
        guard memory.wholeMatch(of: /[0-9]+[KMGTkmgt]?[Bb]?/) != nil else {
            throw ContainerEngineError.invalidArgument(String(localized: "Invalid memory size: \(memory)"))
        }
        return memory
    }

    private static func validUser(_ user: String) throws -> String {
        guard user.wholeMatch(of: /[A-Za-z0-9_][A-Za-z0-9_.\-]*(:[A-Za-z0-9_][A-Za-z0-9_.\-]*)?/) != nil else {
            throw ContainerEngineError.invalidArgument(String(localized: "Invalid user name: \(user)"))
        }
        return user
    }

    private static func variable(_ name: String, _ value: String) throws -> String {
        guard isValidVariableName(name), !value.contains("\0") else {
            throw ContainerEngineError.invalidArgument(String(localized: "Invalid environment variable: \(name)"))
        }
        return name + "=" + value
    }

    private static func label(_ key: String, _ value: String) throws -> String {
        guard !key.isEmpty, !key.hasPrefix("-"), !key.contains("="), !(key + value).contains("\0") else {
            throw ContainerEngineError.invalidArgument(String(localized: "Invalid label: \(key)"))
        }
        return key + "=" + value
    }

    private static func absolutePath(_ path: String) throws -> String {
        guard path.hasPrefix("/"), !path.contains("\0") else {
            throw ContainerEngineError.invalidArgument(String(localized: "The path must be absolute: \(path)"))
        }
        return path
    }

    private static func mountPath(_ path: String) throws -> String {
        guard path.hasPrefix("/"), !path.contains(","), !path.contains("\0"), !path.contains("\n") else {
            throw ContainerEngineError.invalidArgument(String(localized: "Mounted paths must be absolute and can’t contain a comma: \(path)"))
        }
        return path
    }

    private static func validCommand(_ command: [String]) throws -> [String] {
        guard !command.contains(where: { $0.contains("\0") }) else {
            throw ContainerEngineError.invalidArgument(String(localized: "The command contains a null character."))
        }
        return command
    }
}

enum ContainerJSON {
    private struct VersionEntry: Decodable {
        let appName: String?
        let version: String?

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            appName = try? values.decodeIfPresent(String.self, forKey: .appName)
            version = try? values.decodeIfPresent(String.self, forKey: .version)
        }

        private enum CodingKeys: String, CodingKey {
            case appName, version
        }
    }

    private struct StatusEntry: Decodable {
        let status: String?
        let state: String?
        let running: Bool?

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            status = try? values.decodeIfPresent(String.self, forKey: .status)
            state = try? values.decodeIfPresent(String.self, forKey: .state)
            running = try? values.decodeIfPresent(Bool.self, forKey: .running)
        }

        private enum CodingKeys: String, CodingKey {
            case status, state, running
        }
    }

    private struct ListedNetwork: Decodable {
        let address: String?

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            address = (try? values.decodeIfPresent(String.self, forKey: .ipv4Address)) ?? (try? values.decodeIfPresent(String.self, forKey: .address))
        }

        private enum CodingKeys: String, CodingKey {
            case ipv4Address, address
        }
    }

    private struct ListedStatus: Decodable {
        let state: String?
        let networks: [ListedNetwork]?

        init(from decoder: Decoder) throws {
            if let state = try? decoder.singleValueContainer().decode(String.self) {
                self.state = state
                networks = nil
                return
            }
            let values = try decoder.container(keyedBy: CodingKeys.self)
            state = (try? values.decodeIfPresent(String.self, forKey: .state)) ?? (try? values.decodeIfPresent(String.self, forKey: .status))
            networks = try? values.decodeIfPresent([ListedNetwork].self, forKey: .networks)
        }

        private enum CodingKeys: String, CodingKey {
            case state, status, networks
        }
    }

    private struct ListedImage: Decodable {
        let reference: String?

        init(from decoder: Decoder) throws {
            if let reference = try? decoder.singleValueContainer().decode(String.self) {
                self.reference = reference
                return
            }
            let values = try decoder.container(keyedBy: CodingKeys.self)
            reference = (try? values.decodeIfPresent(String.self, forKey: .reference)) ?? (try? values.decodeIfPresent(String.self, forKey: .name))
        }

        private enum CodingKeys: String, CodingKey {
            case reference, name
        }
    }

    private struct ListedConfiguration: Decodable {
        let id: String?
        let image: ListedImage?
        let labels: [String: String]?

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            id = try? values.decodeIfPresent(String.self, forKey: .id)
            image = try? values.decodeIfPresent(ListedImage.self, forKey: .image)
            labels = try? values.decodeIfPresent([String: String].self, forKey: .labels)
        }

        private enum CodingKeys: String, CodingKey {
            case id, image, labels
        }
    }

    private struct ListedContainer: Decodable {
        let summary: ContainerSummary?

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            let configuration = try? values.decodeIfPresent(ListedConfiguration.self, forKey: .configuration)
            let status = try? values.decodeIfPresent(ListedStatus.self, forKey: .status)
            let networks = (try? values.decodeIfPresent([ListedNetwork].self, forKey: .networks)) ?? status?.networks ?? []
            let name = configuration?.id ?? (try? values.decodeIfPresent(String.self, forKey: .id))
            guard let name, !name.isEmpty else {
                summary = nil
                return
            }
            let state = status?.state ?? (try? values.decodeIfPresent(String.self, forKey: .state)) ?? "unknown"
            let address = networks.lazy.compactMap(\.address).first.map { String($0.split(separator: "/").first ?? Substring($0)) }
            summary = ContainerSummary(name: name, state: state, isRunning: state.lowercased() == "running", ipv4Address: address,
                                       image: configuration?.image?.reference, labels: configuration?.labels ?? [:])
        }

        private enum CodingKeys: String, CodingKey {
            case configuration, status, networks, id, state
        }
    }

    static func version(from data: Data, command: String = "system version") throws -> ContainerVersion {
        let entries = try oneOrMany(VersionEntry.self, from: data, command: command)
        let preferred = entries.first { ["container", "container cli", "container-cli"].contains($0.appName?.lowercased() ?? "") }
            ?? entries.first { $0.appName?.lowercased().contains("cli") == true }
            ?? entries.first { $0.appName?.lowercased().contains("apiserver") == false }
            ?? entries.first
        guard let text = preferred?.version, let version = ContainerVersion(text) else {
            throw ContainerEngineError.invalidOutput(command: command, detail: String(localized: "No version found."))
        }
        return version
    }

    static func serviceStatus(from data: Data) -> ContainerServiceStatus {
        guard let entry = try? JSONDecoder().decode(StatusEntry.self, from: data) else { return .running }
        if let running = entry.running { return running ? .running : .stopped }
        guard let state = entry.status ?? entry.state else { return .running }
        return ["running", "ok", "ready"].contains(state.lowercased()) ? .running : .stopped
    }

    static func containers(from data: Data, command: String = "list") throws -> [ContainerSummary] {
        guard !data.allSatisfy({ $0 == 0x20 || $0 == 0x0a || $0 == 0x0d || $0 == 0x09 }) else { return [] }
        return try oneOrMany(ListedContainer.self, from: data, command: command).compactMap(\.summary)
    }

    private static func oneOrMany<Value: Decodable>(_ type: Value.Type, from data: Data, command: String) throws -> [Value] {
        let decoder = JSONDecoder()
        if let many = try? decoder.decode([Value].self, from: data) { return many }
        do { return [try decoder.decode(Value.self, from: data)] }
        catch { throw ContainerEngineError.invalidOutput(command: command, detail: error.localizedDescription) }
    }
}
