#if os(macOS)
import SwiftUI

struct BotNeedsYouList: View {
    @Environment(BotEngine.self) private var engine
    @Environment(WorkspaceStore.self) private var workspace

    var body: some View {
        List(engine.needsYou) { item in
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.botName).font(.headline)
                    Text(item.question).textSelection(.enabled)
                    Text("Waiting since \(item.since.formatted(date: .omitted, time: .shortened))")
                        .font(.caption).foregroundStyle(Color.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                OpenInNewWindowButton(title: "Open Terminal", terminalID: item.terminalID.flatMap { workspace.context(for: $0) == nil ? nil : $0 })
            }
        }
        .overlay {
            if engine.needsYou.isEmpty {
                ContentUnavailableView("Nothing Needs You", systemImage: "checkmark.circle",
                                       description: Text("When a bot’s agent asks a question or waits for an approval, it appears here."))
            }
        }
        .navigationTitle("Needs You")
    }
}
#endif
