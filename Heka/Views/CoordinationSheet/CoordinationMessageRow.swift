import SwiftUI

struct CoordinationMessageRow: View {
    @Environment(WorkspaceStore.self) private var store

    let message: CoordinationMessage

    private var sender: String { name(of: message.from) }
    private var recipient: String { name(of: message.to) }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text("\(sender) → \(recipient) · \(message.kind.rawValue)")
                .font(Font.caption).foregroundStyle(message.awaitsReply ? Color.warning : Color.textSecondary)
            Text(message.text).font(Font.callout).textSelection(.enabled)
        }
    }

    private func name(of terminal: UUID?) -> String {
        guard let terminal else { return String(localized: "You") }
        return store.context(for: terminal)?.terminal.name ?? String(localized: "Closed terminal")
    }
}
