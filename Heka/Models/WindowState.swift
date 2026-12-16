#if os(macOS)
import Foundation
import Observation

@MainActor @Observable final class WindowState: Identifiable {
    let id = UUID()
    let selection = WindowSelection()
    let apps = McpAppHost()
    var focusedPane: UUID?
    var isVisible = true
    var isRegistered = false
    private(set) var selectedContext: TerminalContext?
    private(set) var selectedSubagent: SubagentSelection?
    @ObservationIgnored private unowned let store: WorkspaceStore
    @ObservationIgnored var focusWindow: (@MainActor () -> Void)?

    init(store: WorkspaceStore, selection initial: UUID? = nil) {
        self.store = store
        selection.id = initial
        selectedSubagent = store.sessions.subagent(initial)
        refresh()
        selection.didChange = { [weak self] previous in self?.selectionChanged(from: previous) }
    }

    var persistedSelection: UUID? { selectedSubagent?.terminalID ?? selection.id }

    var displayKey: UUID? {
        guard selectedSubagent == nil, let terminal = selectedContext?.terminal.id else { return nil }
        return store.layout(for: terminal).id
    }

    var focusedLayoutPane: UUID? {
        guard let focusedPane, selectedSubagent == nil, let terminal = selectedContext?.terminal.id,
              store.layout(for: terminal).pane(focusedPane) != nil else { return nil }
        return focusedPane
    }

    var isLeader: Bool { store.windows.first === self }

    func focusPane(_ id: UUID?) {
        if focusedPane != id { focusedPane = id }
    }

    func refresh() {
        let context = store.context(for: persistedSelection)
        if selectedContext != context { selectedContext = context }
    }

    func refreshSubagent() {
        guard let current = selectedSubagent else { return }
        guard let latest = store.sessions.subagent(current.subagent.id) else {
            selection.id = current.terminalID
            return
        }
        if latest != current { selectedSubagent = latest }
    }

    func leaveSubagent() {
        guard let current = selectedSubagent else { return }
        selection.id = current.terminalID
    }

    private func selectionChanged(from previous: UUID?) {
        let before = selectedSubagent?.terminalID ?? previous
        selectedSubagent = store.sessions.subagent(selection.id)
        refresh()
        if focusedPane != nil { focusedPane = nil }
        store.windowSelectionChanged(self, persistedBefore: before)
    }
}
#endif
