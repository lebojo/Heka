import SwiftUI

struct UsageBarRow: View {
    let provider: UsageProvider
    let state: UsageState
    let now: Date

    private var windows: [UsageCompactWindow] {
        state.usage?.compactWindows ?? []
    }

    private var countdown: String? {
        state.usage?.headline?.resetText(from: now)
    }

    private var accessibilityText: String {
        let parts = windows.isEmpty ? [state.usage?.compactSummary].compactMap { $0 } : windows.map { String(localized: "\($0.window.kind.title): \($0.window.percentText) used") }
        let reset = countdown.map { ", " + String(localized: "resets in \($0)") } ?? ""
        return "\(provider.title), " + parts.joined(separator: ", ") + reset
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.xs) {
                HStack(spacing: Spacing.xs) {
                    AgentLogo(agent: provider.agent, size: IconSize.xs).foregroundStyle(Color.textPrimary).accessibilityHidden(true)
                    Text(provider.title).fontWeight(.medium)
                    if state.error != nil {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.warning)
                            .help(state.error ?? "")
                    }
                }
                .padding(.trailing, Spacing.m).frame(maxWidth: .infinity, alignment: .leading)
                if let countdown {
                    Label(countdown, systemImage: "arrow.clockwise")
                        .monospacedDigit()
                        .foregroundStyle(Color.textSecondary)
                }
            }
            .font(.s)
            if windows.isEmpty, let summary = state.usage?.compactSummary {
                Text(summary).font(.xs).foregroundStyle(Color.textSecondary)
            } else {
                HStack(spacing: Spacing.m) {
                    ForEach(windows) { compact in
                        UsageCompactMeter(window: compact.window, title: compact.title)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }
}
