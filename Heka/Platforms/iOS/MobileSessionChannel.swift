import Foundation

struct MobileSessionChannel: SessionChannel {
    let store: MobileWorkspaceStore
    let terminalID: UUID

    private var isNative: Bool { store.session?.turn != nil }

    func sendMessage(_ text: String) async throws {
        guard isNative else {
            try await store.input(Data((text + "\r").utf8), terminal: terminalID, message: text)
            return
        }
        try await store.sendMessage(text, terminal: terminalID)
    }

    func sendControl(_ data: Data) async throws {
        try await store.input(data, terminal: terminalID)
    }

    func runCommand(_ command: AgentCommand) async throws {
        guard isNative else {
            try await store.input(command.input, terminal: terminalID, message: command.text)
            return
        }
        try await store.sendMessage(command.text, terminal: terminalID)
    }

    func interrupt() async throws {
        guard isNative else {
            try await store.input(Data([27]), terminal: terminalID)
            return
        }
        try await store.interrupt(terminal: terminalID)
    }

    func respond(to approvalID: String, with response: AgentApprovalResponse) async throws {
        try await store.respond(to: approvalID, with: response, terminal: terminalID)
    }

    func setAgentOptions(model: String?, effort: String?) async throws {
        try await store.setAgentOptions(model: model, effort: effort, terminal: terminalID)
    }

    func setAgentMode(_ mode: String) async throws {
        try await store.setAgentMode(mode, terminal: terminalID)
    }

    func performPanel(_ request: AgentPanelRequest) async throws {
        try await store.performPanel(request, terminal: terminalID)
    }

    func closePanel(_ id: String) async throws {
        try await store.closePanel(id, terminal: terminalID)
    }
}
