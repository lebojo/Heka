import SwiftUI

struct TerminalIcon: View {
    let agent: TerminalAgent?

    var body: some View {
        Group {
            if let agent {
                TerminalAgentLogo(agent: agent, size: IconSize.s)
            } else {
                Image(systemName: "terminal").font(Font.m).foregroundStyle(Color.textSecondary)
            }
        }
        .accessibilityHidden(true)
    }
}
