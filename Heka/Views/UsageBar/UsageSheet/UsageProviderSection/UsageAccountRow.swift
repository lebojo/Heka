#if os(macOS)
import SwiftUI

struct UsageAccountRow: View {
    @Environment(UsageStore.self) private var usage

    let provider: UsageProvider
    let entry: UsageAccountEntry
    let now: Date

    private var state: UsageState { usage.accountState(of: provider, directory: entry.directory) }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            HStack(spacing: Spacing.s) {
                Text(entry.name).font(.subheadline.weight(.medium))
                if let usage = state.usage {
                    Text([usage.accountLabel, usage.plan].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(Color.textSecondary)
                }
            }
            switch state {
            case .loading:
                HStack(spacing: Spacing.m) {
                    ProgressView().controlSize(.small)
                    Text("Loading…").font(.callout).foregroundStyle(Color.textSecondary)
                }
            case .signedOut:
                Text("Not signed in. Choose Sign In… in Settings → Agents → Accounts.").font(.caption).foregroundStyle(Color.textSecondary)
            case .loaded(let usage), .failed(_, .some(let usage)):
                if usage.windows.isEmpty { Text("No limits reported for this account.").font(.callout).foregroundStyle(Color.textSecondary) }
                ForEach(usage.windows) { window in
                    UsageWindowRow(window: window, now: now)
                }
            case .failed(_, nil):
                EmptyView()
            }
            if let error = state.error {
                Label(error, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Color.warning).textSelection(.enabled)
            }
        }
    }
}
#endif
