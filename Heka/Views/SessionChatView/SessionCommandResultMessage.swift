import SwiftUI

struct SessionCommandResultMessage: View {
    @State private var isPresented = false

    let message: SessionMessage

    private var panel: AgentPanel {
        AgentPanel(resultOf: String((message.title ?? "").drop { $0 == "/" }), text: message.text)
    }

    private var summary: String {
        message.text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
    }

    var body: some View {
        Button { isPresented = true } label: {
            HStack(spacing: Spacing.m) {
                Image(systemName: "doc.plaintext")
                Text(verbatim: message.title ?? "").font(Font.code)
                Text(verbatim: summary).foregroundStyle(Color.textSecondary).lineLimit(1)
                Image(systemName: "chevron.right").foregroundStyle(Color.textTertiary)
            }
            .font(Font.caption)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(isPresented: $isPresented) { SessionPanelSheet(panel: panel) }
    }
}
