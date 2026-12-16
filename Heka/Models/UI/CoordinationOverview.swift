import Foundation

struct CoordinationOverview: Equatable, Sendable {
    struct Thread: Identifiable, Equatable, Sendable {
        let id: UUID
        let messages: [CoordinationMessage]

        var pendingQuestion: CoordinationMessage? { messages.last { $0.to == nil && $0.awaitsReply } }
    }

    let children: [UUID]
    let tasks: [CoordinationTask]
    let threads: [Thread]

    var isEmpty: Bool { children.isEmpty && tasks.isEmpty && threads.isEmpty }

    init(_ state: CoordinationState, terminal: UUID) {
        let descendants = state.descendants(of: terminal)
        children = state.parents.filter { $0.value == terminal }.map(\.key).sorted { $0.uuidString < $1.uuidString }
        tasks = state.describedTasks(of: terminal)
        let grouped = Dictionary(grouping: state.messages(involving: descendants.union([terminal])), by: \.thread)
        threads = grouped.map { Thread(id: $0.key, messages: $0.value) }
            .sorted { ($0.messages.last?.sentAt ?? "") > ($1.messages.last?.sentAt ?? "") }
    }
}
