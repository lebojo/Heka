#if os(macOS)
import SwiftUI

struct UsageProviderContent: View {
    let provider: UsageProvider
    let state: UsageState
    let now: Date

    var body: some View {
        switch state {
        case .loading:
            HStack(spacing: Spacing.m) {
                ProgressView().controlSize(.small)
                Text("Loading…").font(.callout).foregroundStyle(Color.textSecondary)
            }
        case .signedOut:
            HStack(alignment: .center, spacing: Spacing.xxl) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("Not Signed In").font(.label)
                    Text(provider.signInHint).font(.caption).foregroundStyle(Color.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                UsageSignInButton(provider: provider)
            }
        case .loaded(let usage), .failed(_, .some(let usage)):
            if usage.windows.isEmpty && usage.facts.isEmpty && usage.gaps.isEmpty {
                Text("No limits reported for this account.").font(.callout).foregroundStyle(Color.textSecondary)
            }
            ForEach(usage.windows) { window in
                UsageWindowRow(window: window, now: now)
            }
            ForEach(usage.facts) { fact in
                UsageFactRow(fact: fact)
            }
            if let spend = usage.spend {
                UsageSpendRow(spend: spend)
            }
            if let breakdown = usage.breakdown {
                UsageBreakdownList(breakdown: breakdown)
            }
            ForEach(usage.gaps, id: \.self) { gap in
                UsageGapRow(gap: gap)
            }
        case .failed(_, nil):
            EmptyView()
        }
    }
}
#endif
