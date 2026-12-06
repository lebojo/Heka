import Foundation

@MainActor protocol SessionChannel {
    var terminalID: UUID { get }

    func sendMessage(_ text: String) async throws
    func sendControl(_ data: Data) async throws
    func runCommand(_ command: AgentCommand) async throws
    func interrupt() async throws
    func respond(to approvalID: String, with response: AgentApprovalResponse) async throws
    func setAgentOptions(model: String?, effort: String?) async throws
    func setAgentMode(_ mode: String) async throws
    func performPanel(_ request: AgentPanelRequest) async throws
    func closePanel(_ id: String) async throws
}
