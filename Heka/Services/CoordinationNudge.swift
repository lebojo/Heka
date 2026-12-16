import Foundation

extension CoordinationService {
    static func typingNotices(in store: WorkspaceStore) -> @MainActor (UUID, String) async -> String? {
        { [store] recipient, notice in
            await store.sessions.refreshAgents()
            guard let session = store.sessions.session(recipient), store.sessions.runningAgents[recipient] != nil, !session.hasExited, session.agentStatus == .ready else {
                return String(localized: "Not nudged: the recipient isn’t an agent waiting for input. It will see the message with heka message inbox.")
            }
            do {
                try session.ensureAgentCanReceiveText()
                try await session.type(notice, submitting: true, from: .remote)
                return nil
            } catch {
                return String(localized: "Not nudged: \(error.localizedDescription)")
            }
        }
    }
}
