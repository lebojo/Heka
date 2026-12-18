import SwiftUI

struct McpAppControls: View {
    @AppStorage(McpAppSettings.opensAutomaticallyKey) private var opensAutomatically = false

    @Environment(\.mcpApps) private var access
    @Environment(\.colorScheme) private var colorScheme

    let app: McpAppReference

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            if let access {
                let host = access.host
                if let page = host.page(for: app) {
                    HStack(spacing: Spacing.m) {
                        Button("Close View", systemImage: "chevron.up") { host.dismiss(app) }
                        if page.isCalling {
                            ProgressView().controlSize(.small)
                            Text("Waiting for the tool. Approve it in the chat if asked.").font(Font.caption).foregroundStyle(Color.textSecondary)
                        }
                    }
                    McpAppLiveView(page: page)
                } else {
                    Button("Open Interactive View", systemImage: "rectangle.expand.vertical") { host.open(app, access: access, isDark: isDark) }
                    Text("The view comes from the MCP server and runs only when you open it.").font(Font.caption).foregroundStyle(Color.textSecondary)
                }
            } else {
                Text("Available in a native session on the Mac.").font(Font.caption).foregroundStyle(Color.textSecondary)
            }
        }
        .task {
            guard opensAutomatically, let access, access.host.page == nil, !access.host.isDismissed(app) else { return }
            access.host.open(app, access: access, isDark: isDark)
        }
        .onAppear { access?.host.show(app) }
        .onDisappear { access?.host.hide(app) }
        .onChange(of: colorScheme) { access?.host.page(for: app)?.setDark(isDark) }
    }
}
