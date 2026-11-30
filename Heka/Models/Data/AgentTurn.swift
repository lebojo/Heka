import Foundation

struct AgentTurn: Codable, Equatable, Sendable {
    enum State: String, Codable, Sendable {
        case idle, running, awaitingApproval
    }

    var state: State = .idle
    var approvals: [AgentApproval] = []
    var outcome: AgentTurnOutcome?
    var error: String?
    var hasExited = false
    var options: NativeAgentOptions?
    var panel: AgentPanel?

    var status: AgentStatus {
        switch state {
        case .idle: .ready
        case .running: .working
        case .awaitingApproval: .waitingForInput
        }
    }

    var isBusy: Bool { state != .idle }

    func approval(_ id: String) -> AgentApproval? {
        approvals.first { $0.id == id }
    }
}
