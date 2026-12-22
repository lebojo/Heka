import SwiftUI

struct UsageSheet: View {
    @Environment(UsageStore.self) private var usage
    @Environment(AgentAccountStore.self) private var accounts
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: Spacing.xl) {
                HStack {
                    Text("Agent Usage").font(.sheetTitle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if usage.isRefreshing { ProgressView().controlSize(.small) }
                    Button { Task { await refresh() } } label: { Image(systemName: "arrow.clockwise") }
                        .disabled(usage.isRefreshing)
                        .help("Refresh")
                        .accessibilityLabel("Refresh Usage")
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.xl) {
                        ForEach(usage.providers) { provider in
                            UsageProviderSection(provider: provider, state: usage.state(for: provider), now: context.date)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: Dimension.Usage.sheetContentMaxHeight)
                .fixedSize(horizontal: false, vertical: true)
                HStack {
                    if let lastRefresh = usage.lastRefresh {
                        Text("Updated \(lastRefresh.formatted(.relative(presentation: .named)))")
                            .font(.caption).foregroundStyle(Color.textSecondary)
                    }
                    Button("Close") { dismiss() }.keyboardShortcut(.defaultAction)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .padding(Spacing.xxl)
            .frame(width: Dimension.Sheet.width)
        }
        .task(id: accounts.activeIDs) { await refreshAccounts(minimumAge: 300) }
    }

    private func refresh() async {
        async let accounts: Void = refreshAccounts(minimumAge: 0)
        await usage.refresh()
        await accounts
    }

    private func refreshAccounts(minimumAge: TimeInterval) async {
        for provider in usage.providers where provider.agent.accountVariable != nil {
            await usage.refreshAccounts(of: provider, minimumAge: minimumAge)
        }
    }
}
