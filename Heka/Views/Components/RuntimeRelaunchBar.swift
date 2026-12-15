import SwiftUI

struct RuntimeRelaunchBar: View {
    let agent: ConversationAgent
    let relaunch: RuntimeRelaunch
    let isBusy: Bool
    let isRuntimeEnabled: Bool
    let action: () -> Void

    private var buttonHelp: LocalizedStringKey {
        if !isRuntimeEnabled { return "Turn on \(agent.title) in Settings → Agents → Native Runtime to relaunch it with the SDK" }
        if isBusy { return "Available once the agent’s turn has ended" }
        if !relaunch.isReady { return "Available once Heka has found this conversation" }
        return "Stop the agent in the terminal and resume the conversation on Heka’s native runtime (experimental)"
    }

    var body: some View {
        HStack(spacing: Spacing.m) {
            Label("Running in the terminal, not on the native runtime", systemImage: "info.circle")
                .foregroundStyle(Color.textSecondary)
                .lineLimit(1)
                .help("\(agent.title) was started in the terminal. Chat follows its conversation, but approvals and interactive menus stay in Terminal, and paired devices can’t answer them. Relaunch it with the SDK to run it on Heka’s native runtime.")
            if relaunch.isRelaunching {
                ProgressView()
                    .controlSize(.mini)
                    .accessibilityLabel("Relaunching with the SDK")
            } else {
                Button("Relaunch with SDK (experimental)", action: action)
                    .disabled(!isRuntimeEnabled || !relaunch.isReady || isBusy)
                    .help(buttonHelp)
            }
            Spacer(minLength: 0)
        }
        .font(Font.caption)
        .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small)
        .padding(.horizontal, Spacing.l).padding(.vertical, Spacing.s)
        .frame(maxWidth: .infinity)
        .background(Material.bar)
    }
}
