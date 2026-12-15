import Foundation

struct TerminalSendWarning {
    let agent: ConversationAgent
    let enablesRuntime: Bool
    let canSwitch: Bool
    let switchToRuntime: @MainActor () -> Void
    let sendAnyway: @MainActor () -> Void
}
