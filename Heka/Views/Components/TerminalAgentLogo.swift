import SwiftUI

struct TerminalAgentLogo: View {
    let agent: TerminalAgent
    let size: CGFloat

    var body: some View {
        switch agent {
        case .integrated(let agent): AgentLogo(agent: agent, size: size)
        case .generic(let agent): AgentMonogram(agent: agent, size: size)
        }
    }
}
