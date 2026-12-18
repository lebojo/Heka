#if os(macOS)
import SwiftUI

struct UsageAccountsList: View {
    @Environment(AgentAccountStore.self) private var accounts
    @Environment(UsageStore.self) private var usage

    let provider: UsageProvider
    let now: Date

    private var entries: [UsageAccountEntry] {
        let active = accounts.active(for: provider.agent)?.directory
        let all = [UsageAccountEntry(name: String(localized: "Default"), directory: nil)]
            + accounts.accounts(for: provider.agent).map { UsageAccountEntry(name: $0.name, directory: $0.directory) }
        return all.filter { $0.directory != active }
    }

    private var roomNames: [String] {
        let directories = usage.directoriesWithRoom(for: provider)
        return entries.filter { directories.contains($0.directory) }.map(\.name)
    }

    var body: some View {
        if !accounts.accounts(for: provider.agent).isEmpty {
            Divider()
            if !roomNames.isEmpty {
                Label("The limit is reached on this account. \(roomNames.formatted(.list(type: .and))) still has room.", systemImage: "arrow.triangle.swap")
                    .font(.caption).foregroundStyle(Color.warning)
            }
            ForEach(entries) { entry in
                UsageAccountRow(provider: provider, entry: entry, now: now)
            }
            Text("Switching takes effect for the next launch. Running sessions keep their account.")
                .font(.caption).foregroundStyle(Color.textSecondary)
        }
    }
}

struct UsageAccountEntry: Identifiable {
    let name: String
    let directory: String?
    var id: String { directory ?? "" }
}
#endif
