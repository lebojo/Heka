import SwiftUI

struct SessionMcpAppCard: View {
    let message: SessionMessage
    let app: McpAppReference

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            Label {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("\(app.tool) returned an interactive view").font(Font.chatQuestion)
                    Text(verbatim: app.server).font(Font.caption).foregroundStyle(Color.textSecondary)
                }
            } icon: {
                Image(systemName: "rectangle.on.rectangle").foregroundStyle(Color.accentColor)
            }
            #if os(macOS)
            McpAppControls(app: app)
            #else
            Text("Available in a native session on the Mac.").font(Font.caption).foregroundStyle(Color.textSecondary)
            #endif
            SessionToolMessage(message: message)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.l)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.l))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.l).strokeBorder(Color.accentColor.opacity(0.3), lineWidth: Stroke.hairline)
        }
        .accessibilityElement(children: .contain)
    }
}
