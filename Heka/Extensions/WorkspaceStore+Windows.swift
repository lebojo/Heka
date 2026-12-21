#if os(macOS)
import Foundation

extension WorkspaceStore {
    var everyWindow: [WindowState] { windows + [fallbackWindowState] }

    var hasVisibleWindow: Bool { windows.contains(where: \.isVisible) }

    func makeWindow(for seed: WindowSeed) -> WindowState {
        let requested = seed.terminalID.flatMap { context(for: $0) == nil ? nil : $0 }
        return WindowState(store: self, selection: requested ?? (windows.isEmpty ? fallbackWindowState.selection.id : nil))
    }

    func register(_ window: WindowState, for seed: WindowSeed) {
        guard !windows.contains(where: { $0 === window }) else { return }
        windows.append(window)
        window.isRegistered = true
        if windows.count == 1 { activate(window) }
        updateOwnership(of: window)
        if seed.takesOver, let key = window.displayKey { displayOwnership.claim(key, for: window.id) }
    }

    func unregister(_ window: WindowState) {
        guard windows.contains(where: { $0 === window }) else { return }
        if windows.count == 1 { fallbackWindowState.selection.id = window.persistedSelection }
        windows.removeAll { $0 === window }
        window.isRegistered = false
        displayOwnership.remove(window.id)
        if discardRequest?.windowID == window.id { discardRequest = nil }
        if activeWindow === window { activate(windows.last ?? fallbackWindowState) }
    }

    func activate(_ window: WindowState) {
        guard activeWindow !== window else { return }
        let before = persistedSelection
        activeWindow = window
        if before != persistedSelection { save() }
    }

    func windowSelectionChanged(_ window: WindowState, persistedBefore: UUID?) {
        updateOwnership(of: window)
        if persistedBefore != window.persistedSelection {
            recordRecentTerminal(of: window)
            if window !== activeWindow { save() }
        }
        if window === activeWindow, persistedBefore != window.persistedSelection { save() }
    }

    func refreshWindows() {
        let all = everyWindow
        all.forEach { $0.refresh() }
        if !restoring, !staleRepairPending, hasStaleSelection {
            staleRepairPending = true
            Task {
                staleRepairPending = false
                repairStaleSelections()
            }
        }
        for window in [activeWindow!] + all.filter({ $0 !== activeWindow }) { updateOwnership(of: window) }
    }

    func selectsVisibleProject(_ window: WindowState) -> Bool {
        visibleProjects.contains { $0.id == window.selection.id }
    }

    private var hasStaleSelection: Bool {
        fallbackWindowState != nil && everyWindow.contains {
            $0.selection.id != nil && $0.selectedContext == nil && $0.selectedSubagent == nil && !selectsVisibleProject($0)
        }
    }

    func repairStaleSelections() {
        if hasStaleSelection { repairSelection() }
    }

    func showHere(_ window: WindowState) {
        guard let key = window.displayKey else { return }
        displayOwnership.claim(key, for: window.id)
    }

    func focusOwner(of window: WindowState) {
        guard let owner = displayOwnership.shownElsewhere(window.id) else { return }
        windows.first { $0.id == owner }?.focusWindow?()
    }

    private func updateOwnership(of window: WindowState) {
        guard windows.contains(where: { $0 === window }) else { return }
        var next = displayOwnership
        next.show(window.displayKey, in: window.id)
        if next != displayOwnership { displayOwnership = next }
    }
}
#endif
