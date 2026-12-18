import SwiftUI

struct AgentMonogram: View {
    let agent: GenericAgent
    let size: CGFloat

    private var color: Color {
        let palette: [Color] = [.blue, .green, .orange, .pink, .purple, .teal, .indigo, .mint, .red, .brown, .cyan, .yellow]
        return palette[agent.colorIndex % palette.count]
    }

    var body: some View {
        Text(verbatim: agent.monogram)
            .font(.system(size: size * 0.5, weight: .bold, design: .rounded))
            .minimumScaleFactor(0.5)
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(color.opacity(0.18), in: RoundedRectangle(cornerRadius: size * 0.25, style: .continuous))
            .accessibilityHidden(true)
    }
}
