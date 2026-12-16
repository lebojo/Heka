#if os(macOS)
import SwiftUI

struct BotStatusRow: View {
    @Environment(BotEngine.self) private var engine

    let bot: Bot
    let kind: BotConnectorKind

    private var key: BotEngine.Key { BotEngine.Key(bot: bot.id, kind: kind) }

    private var status: (text: String, symbol: String, isProblem: Bool) {
        guard bot.isEnabled else { return (String(localized: "Off: the bot is disabled."), "pause.circle", false) }
        switch engine.statuses[key] {
        case nil, .connecting?: return (String(localized: "Connecting…"), "arrow.triangle.2.circlepath", false)
        case .connected?: return (String(localized: "Connected"), "checkmark.circle.fill", false)
        case .retrying(let reason, let date)?:
            return (String(localized: "\(reason) Next try \(date.formatted(date: .omitted, time: .standard))."), "exclamationmark.arrow.circlepath", true)
        case .rateLimited(let reason, let date)?:
            return (String(localized: "\(reason) Retry at \(date.formatted(date: .omitted, time: .standard))."), "hourglass", true)
        case .failed(let reason)?:
            return (String(localized: "Stopped: \(reason)"), "xmark.octagon.fill", true)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label {
                Text("\(kind.title): \(status.text)").textSelection(.enabled)
            } icon: {
                Image(systemName: status.symbol).foregroundStyle(status.isProblem ? Color.danger : Color.textSecondary)
            }
            if let problem = engine.postProblems[key] {
                Text(problem).font(.caption).foregroundStyle(Color.warning).textSelection(.enabled)
            }
        }
    }
}
#endif
