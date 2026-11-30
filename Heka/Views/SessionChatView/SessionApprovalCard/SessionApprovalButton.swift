import SwiftUI

struct SessionApprovalButton: View {
    @Environment(SessionChat.self) private var chat

    let approval: AgentApproval
    let response: AgentApprovalResponse
    let title: String
    let role: ButtonRole?
    let isPrimary: Bool

    private var button: some View {
        Button(role: role) {
            Task { _ = await chat.respond(to: approval, with: response) }
        } label: {
            Text(verbatim: title)
        }
    }

    var body: some View {
        if isPrimary {
            button.buttonStyle(.borderedProminent)
        } else {
            button.buttonStyle(.bordered)
        }
    }
}
