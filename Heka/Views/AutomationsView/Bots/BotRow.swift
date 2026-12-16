#if os(macOS)
import SwiftUI

struct BotRow: View {
    @Environment(BotEngine.self) private var engine

    let bot: Bot

    private var problem: String? {
        bot.enabledConnectors.compactMap { kind -> String? in
            if case .failed(let reason) = engine.statuses[BotEngine.Key(bot: bot.id, kind: kind)] { reason } else { nil }
        }.first
    }

    private var summary: String {
        if !bot.isEnabled { return String(localized: "Disabled") }
        if bot.enabledConnectors.isEmpty { return String(localized: "No connector yet") }
        return bot.enabledConnectors.map(\.title).joined(separator: ", ")
    }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(bot.name).font(.headline)
                Text(summary).font(.caption).foregroundStyle(Color.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let problem {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.danger).help(problem)
            }
            Toggle("Enabled", isOn: Binding(get: { bot.isEnabled }, set: { engine.setEnabled(bot.id, $0) }))
                .labelsHidden()
                .toggleStyle(.switch)
                .disabled(engine.store.isReadOnly)
        }
    }
}
#endif
