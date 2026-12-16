#if os(macOS)
import SwiftUI

struct AutomationBanner: View {
    @Environment(AutomationEngine.self) private var engine

    private var store: AutomationStore { engine.store }

    private var messages: [String] {
        let names = Dictionary(uniqueKeysWithValues: store.automations.map { ($0.id, $0.name) })
        let paused = engine.blockers.compactMap { id, blocker -> String? in
            guard case .paused(let reason) = blocker, let name = names[id] else { return nil }
            return String(localized: "“\(name)” is paused. \(reason)")
        }
        return [store.loadError, store.persistenceError].compactMap { $0 } + paused.sorted()
    }

    var body: some View {
        if !messages.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(messages, id: \.self) { message in
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .textSelection(.enabled)
                }
                if store.isReadOnly {
                    Button("Retry") { store.retryLoading() }
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.warning.opacity(0.2))
        }
    }
}
#endif
