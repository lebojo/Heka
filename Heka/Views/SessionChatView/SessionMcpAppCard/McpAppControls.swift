import SwiftUI

struct McpAppControls: View {
    @AppStorage(McpAppSettings.opensAutomaticallyKey) private var opensAutomatically = false

    @Environment(McpAppHost.self) private var host: McpAppHost?
    @Environment(\.colorScheme) private var colorScheme

    let app: McpAppReference

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            if let host {
                if let page = host.page(for: app) {
                    HStack(spacing: Spacing.m) {
                        Button("Close View", systemImage: "chevron.up") { host.close(app) }
                        if page.isCalling {
                            ProgressView().controlSize(.small)
                            Text("Waiting for the tool. Approve it in the chat if asked.").font(Font.caption).foregroundStyle(Color.textSecondary)
                        }
                    }
                    McpAppLiveView(page: page)
                } else {
                    Button("Open Interactive View", systemImage: "rectangle.expand.vertical") { host.open(app, isDark: isDark) }
                    Text("The view comes from the MCP server and runs only when you open it.").font(Font.caption).foregroundStyle(Color.textSecondary)
                }
            } else {
                Text("Available in a native session on the Mac.").font(Font.caption).foregroundStyle(Color.textSecondary)
            }
        }
        .task {
            guard opensAutomatically, let host, host.page == nil else { return }
            host.open(app, isDark: isDark)
        }
        .onAppear { host?.show(app) }
        .onDisappear { host?.hide(app) }
        .onChange(of: colorScheme) { host?.page(for: app)?.setDark(isDark) }
    }
}
