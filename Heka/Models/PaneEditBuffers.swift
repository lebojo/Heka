import Foundation

@MainActor final class PaneEditBuffers {
    struct Entry: Equatable {
        let text: String
        let saved: String
    }

    private var entries: [UUID: Entry] = [:]

    var isEmpty: Bool { entries.isEmpty }

    func entry(for pane: UUID) -> Entry? { entries[pane] }

    func isDirty(_ pane: UUID) -> Bool { entries[pane] != nil }

    func record(text: String, saved: String, for pane: UUID) {
        entries[pane] = text == saved ? nil : Entry(text: text, saved: saved)
    }

    func clear(_ pane: UUID) { entries[pane] = nil }

    func prune(keeping panes: @autoclosure () -> Set<UUID>) {
        guard !entries.isEmpty else { return }
        let alive = panes()
        entries = entries.filter { alive.contains($0.key) }
    }
}

struct PaneEdits {
    let buffers: PaneEditBuffers
    let paneID: UUID
    let focus: () -> Void
}

struct DiscardRequest: Identifiable, Equatable {
    enum Action: Equatable {
        case closePane(UUID)
        case openFile(UUID, String)
        case closeTerminal(UUID)
        case moveTerminal(UUID, UUID, DropEdge)
        case remove(Removal, BranchRemoval)
    }

    let id = UUID()
    let windowID: UUID
    let titles: [String]
    let action: Action
}
