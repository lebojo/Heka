import Foundation

struct AgentRuntimeTool: Equatable, Sendable {
    let id: String
    var name: String
    var summary: String
    var detail: String?
    var output: String?
    var state: SessionMessage.ToolState
    var app: McpAppReference?
}

enum AgentRuntimeEvent: Equatable, Sendable {
    case sessionStarted(id: String)
    case turnStarted(id: String?)
    case history([AgentRuntimeEvent])
    case userMessage(id: String, text: String)
    case assistantText(id: String, text: String)
    case reasoning(id: String, text: String)
    case tool(AgentRuntimeTool)
    case approvalRequested(AgentApproval)
    case approvalResolved(id: String)
    case options(AgentOptionsReport)
    case nativeOptions(NativeAgentOptions)
    case notice(String)
    case commandResult(command: String, text: String)
    case turnEnded(id: String?, outcome: AgentTurnOutcome, error: String?)
    case idle
    case exited(error: String?)
}

struct AgentRuntimeStart: Equatable, Sendable {
    let directory: String
    var resume: String?
    var model: String?
    var effort: String?
    var mode: String?
    var skipsPermissions = false
}

struct AgentRuntimeTerminal: Equatable, Sendable {
    let command: [String]
    var environment: [String: String] = [:]
}

struct AgentRuntimeCapabilities: OptionSet, Sendable {
    let rawValue: Int

    static let liveAttach = AgentRuntimeCapabilities(rawValue: 1 << 0)
    static let steer = AgentRuntimeCapabilities(rawValue: 1 << 1)
    static let sessionApproval = AgentRuntimeCapabilities(rawValue: 1 << 2)
    static let questions = AgentRuntimeCapabilities(rawValue: 1 << 3)
}

enum AgentRuntimeError: LocalizedError, Equatable, Sendable {
    case executableNotFound(String)
    case unsupportedVersion(String)
    case notStarted
    case busy
    case unknownApproval
    case unknownModel(String)
    case unknownMode(String)
    case protocolError(String)
    case exited(String?)

    var errorDescription: String? {
        switch self {
        case .executableNotFound(let name): String(localized: "\(name) is not installed or not in your PATH.")
        case .unsupportedVersion(let detail): String(localized: "This version is not supported: \(detail)")
        case .notStarted: String(localized: "The agent session has not started.")
        case .busy: String(localized: "The agent is already working on a turn.")
        case .unknownApproval: String(localized: "This request has already been answered.")
        case .unknownModel(let model): String(localized: "The agent doesn’t offer the model \(model).")
        case .unknownMode(let mode): String(localized: "The agent doesn’t offer the mode \(mode).")
        case .protocolError(let message): message
        case .exited(let message): message ?? String(localized: "The agent stopped.")
        }
    }
}

protocol AgentRuntime: AnyObject, Sendable {
    var provider: SessionChatSource { get }
    var capabilities: AgentRuntimeCapabilities { get }
    var events: AsyncStream<AgentRuntimeEvent> { get }
    var accountDirectory: String? { get }

    func start(_ request: AgentRuntimeStart) async throws -> String
    func send(_ text: String) async throws
    func interrupt() async throws
    func respond(to approvalID: String, with response: AgentApprovalResponse) async throws
    func setOptions(model: String?, effort: String?) async throws
    func setMode(_ id: String) async throws
    func terminal() async -> AgentRuntimeTerminal?
    func stop() async
    func openPanel(_ invocation: RuntimeSlashInvocation) async throws -> AgentPanel?
    func performPanel(_ request: AgentPanelRequest) async throws -> AgentPanelOutcome
}

extension AgentRuntime {
    var accountDirectory: String? { nil }

    func setMode(_ id: String) async throws {
        throw AgentRuntimeError.protocolError(String(localized: "This agent has no modes."))
    }

    func openPanel(_ invocation: RuntimeSlashInvocation) async throws -> AgentPanel? { nil }

    func performPanel(_ request: AgentPanelRequest) async throws -> AgentPanelOutcome { .close(notice: nil) }
}
