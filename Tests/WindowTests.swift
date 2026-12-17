import Darwin
import Foundation

enum WindowTests {
    static func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        guard condition() else { throw NSError(domain: "WindowTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "FAIL: " + message]) }
    }

    static func ownership() throws {
        let a = UUID(), b = UUID(), c = UUID(), k1 = UUID(), k2 = UUID()
        var o = DisplayOwnership()
        o.show(k1, in: a)
        o.show(k1, in: b)
        try require(o.owner(of: k1) == a && o.displays(a) && !o.displays(b) && o.shownElsewhere(b) == a && o.shownElsewhere(a) == nil,
                    "The first window to show a terminal owns it; the second shows a placeholder")
        o.show(k2, in: a)
        try require(o.owner(of: k1) == b && o.displays(b) && o.owner(of: k2) == a && o.shownElsewhere(b) == nil,
                    "When the owner moves to another terminal, the window waiting for the first one takes over")
        o.show(k2, in: b)
        o.claim(k2, for: b)
        try require(o.owner(of: k2) == b && o.shownElsewhere(a) == b && o.owner(of: k1) == nil, "Show Here moves the terminal to the asking window")
        o.claim(k2, for: a)
        try require(o.owner(of: k2) == a && o.shownElsewhere(b) == a, "Show Here works back and forth")
        o.remove(a)
        try require(o.owner(of: k2) == b && o.displays(b) && o.shownElsewhere(a) == nil, "Closing the owner releases the terminal to the other window")
        o.show(nil, in: b)
        try require(o.owner(of: k2) == nil && !o.displays(b), "A window showing nothing owns nothing")

        var restored = DisplayOwnership()
        for window in [a, b, c] { restored.show(k1, in: window) }
        try require(restored.owner(of: k1) == a && restored.shownElsewhere(b) == a && restored.shownElsewhere(c) == a,
                    "Three restored windows holding the same terminal: exactly one displays it")
        restored.remove(a)
        try require(restored.owner(of: k1) == b, "The next window in opening order takes over")
        restored.show(k2, in: b)
        try require(restored.owner(of: k1) == c && restored.owner(of: k2) == b, "Takeover follows the opening order")
        restored.remove(UUID())
        restored.show(k1, in: c)
        try require(restored.owner(of: k1) == c, "Showing again what a window already owns changes nothing")
        var copy = restored
        copy.show(k1, in: c)
        try require(copy == restored, "Ownership updates are idempotent")
        print("PASS display ownership")
    }

    static func seeds() throws {
        let seed = WindowSeed(terminalID: UUID(), takesOver: true)
        let reloaded = try JSONDecoder().decode(WindowSeed.self, from: JSONEncoder().encode(seed))
        try require(reloaded == seed && WindowSeed() != WindowSeed(), "A window seed round-trips and each new window gets its own")
        print("PASS window seeds")
    }

    @MainActor static func residentMegabytes() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : 0
    }

    @MainActor static func store(root: URL) async throws {
        let file = root.appendingPathComponent("windows.json")
        var projects: [Project] = []
        for index in 0..<3 {
            projects.append(Project(url: root.appendingPathComponent("window-\(index)"),
                                    terminals: [TerminalRecord(name: "One"), TerminalRecord(name: "Two")]))
        }
        let first = projects[0].worktrees[0].terminals[0].id, second = projects[0].worktrees[0].terminals[1].id
        let other = projects[1].worktrees[0].terminals[0].id
        try WorkspaceDisk.save(Workspace(folders: [], projects: projects, selection: first), to: file)
        let store = WorkspaceStore(fileURL: file)
        try require(store.selection == first && store.windows.isEmpty, "Without a window, the saved selection is kept for the first one")

        let a = store.makeWindow(for: WindowSeed())
        try require(a.selection.id == first, "The first window starts on the saved selection")
        store.register(a, for: WindowSeed())
        try require(store.activeWindow === a && a.isLeader && a.isRegistered && store.displayOwnership.displays(a.id), "The first window is active, leads and shows its terminal")

        let b = store.makeWindow(for: WindowSeed())
        try require(b.selection.id == nil, "A new window starts empty")
        store.register(b, for: WindowSeed())
        try require(store.activeWindow === a, "A window that opens does not take the key from the active one by itself")
        store.activate(b)
        try require(store.activeWindow === b && !b.isLeader && a.isLeader, "The newest window is active and only the first one leads")
        b.selection.id = second
        try require(a.selectedContext?.terminal.id == first && b.selectedContext?.terminal.id == second && store.selectedContext?.terminal.id == second,
                    "Each window keeps its own selection; the store follows the key window")
        try require(store.displayOwnership.displays(a.id) && store.displayOwnership.displays(b.id), "Two terminals, two owners")

        b.selection.id = first
        try require(store.displayOwnership.shownElsewhere(b.id) == a.id && store.displayOwnership.displays(a.id), "A terminal shown in one window is a placeholder in the other")
        store.showHere(b)
        try require(store.displayOwnership.displays(b.id) && store.displayOwnership.shownElsewhere(a.id) == b.id, "Show Here moves the terminal to the window that asks")
        b.selection.id = second
        try require(store.displayOwnership.displays(a.id), "Leaving a terminal hands it back to the window waiting for it")

        var focused: [UUID] = []
        a.focusWindow = { focused.append(a.id) }
        try store.reveal(.terminal(first))
        try require(b.selection.id == second && a.selection.id == first && focused == [a.id],
                    "Revealing a terminal that another window shows brings that window forward instead of taking the terminal")
        try store.reveal(.terminal(other))
        try require(b.selection.id == other && focused == [a.id], "A terminal nobody shows opens in the key window")
        b.selection.id = second
        store.activate(a)
        store.selection = other
        try require(a.selection.id == other && b.selection.id == second && store.persistedSelection == other, "Store actions apply to the key window only")
        try await store.flushPersistence()
        let savedOther = try WorkspaceDisk.load(from: file).selection
        try require(savedOther == other, "The key window's selection is the one saved")
        store.activate(b)
        try require(store.hasUnsavedChanges, "Changing the key window changes what is saved")
        try await store.flushPersistence()
        let savedSecond = try WorkspaceDisk.load(from: file).selection
        try require(savedSecond == second, "The saved selection follows the key window")

        a.focusPane(UUID())
        try require(b.focusedPane == nil && store.focusedPane == nil, "Pane focus belongs to a window")
        a.selection.id = first
        try require(a.focusedPane == nil, "A new selection clears the pane focus of its window only")

        let third = store.makeWindow(for: WindowSeed(terminalID: second, takesOver: true))
        store.register(third, for: WindowSeed(terminalID: second, takesOver: true))
        store.activate(third)
        try require(store.displayOwnership.displays(third.id) && store.displayOwnership.shownElsewhere(b.id) == third.id,
                    "Open in New Window moves the terminal to the new window")
        store.closeTerminal(second)
        try require(a.selection.id == first && store.windows.allSatisfy { $0.selectedContext?.terminal.id != second && $0.persistedSelection != second },
                    "Closing a terminal moves the windows that showed it and leaves the others alone")
        try require(b.selection.id == first && third.selection.id == first, "Windows that showed a closed terminal go to its neighbour, not to the welcome view: \(String(describing: b.selection.id))")

        a.isVisible = false; b.isVisible = false; third.isVisible = false
        try require(!store.hasVisibleWindow, "No visible window pauses the refreshes")
        b.isVisible = true
        try require(store.hasVisibleWindow, "One visible window is enough to refresh")

        store.activate(a)
        let worktreeID = projects[0].worktrees[0].id
        try require(store.openPane(.file(FilePane(path: "notes.md")), in: worktreeID), "A pane opens beside the terminal of the key window")
        let editedPane = store.layout(for: first).panes[0].id
        store.paneEdits.record(text: "edited", saved: "", for: editedPane)
        store.requestClosePane(editedPane)
        try require(store.discardRequest?.windowID == a.id, "The discard confirmation belongs to the window that asked")
        store.unregister(a)
        try require(store.discardRequest == nil && store.paneEdits.isDirty(editedPane) && store.layout(for: first).pane(editedPane) != nil,
                    "Closing the asking window cancels its question and keeps the pane and its unsaved edits")
        store.activate(third)
        try require(b.isLeader && store.windows.count == 2 && store.activeWindow === third, "Closing the leader passes the lead on")
        store.unregister(b)
        store.unregister(third)
        try require(store.windows.isEmpty && store.activeWindow === store.fallbackWindowState, "Closing the last window keeps the store usable")
        let reopened = store.makeWindow(for: WindowSeed())
        try require(reopened.selection.id == store.selection, "A window opened after closing the last one resumes the last selection")
        print("PASS per-window selection, ownership and lifecycle")

        let restoredRoot = root.appendingPathComponent("restore.json")
        try WorkspaceDisk.save(Workspace(folders: [], projects: projects, selection: first), to: restoredRoot)
        let restoring = WorkspaceStore(fileURL: restoredRoot)
        let restored = (0..<2).map { _ in WindowState(store: restoring, selection: first) }
        restored.forEach { restoring.register($0, for: WindowSeed(terminalID: first)) }
        try require(restored.filter { restoring.displayOwnership.displays($0.id) }.count == 1, "Two restored windows holding one terminal: one displays it")
        print("PASS restored windows sharing a terminal")

        let splitRoot = root.appendingPathComponent("split.json")
        try WorkspaceDisk.save(Workspace(folders: [], projects: projects, selection: nil), to: splitRoot)
        let splitting = WorkspaceStore(fileURL: splitRoot)
        let waiting = WindowState(store: splitting, selection: first)
        splitting.register(waiting, for: WindowSeed())
        let owner = WindowState(store: splitting, selection: first)
        splitting.register(owner, for: WindowSeed(terminalID: first, takesOver: true))
        splitting.activate(owner)
        try require(splitting.displayOwnership.displays(owner.id), "The window opened on a terminal owns it")
        _ = try splitting.splitTerminal(first, axis: .horizontal)
        try require(splitting.displayOwnership.displays(owner.id) && splitting.displayOwnership.shownElsewhere(waiting.id) == owner.id,
                    "Splitting a terminal keeps it in the window that owned it, whatever the opening order")
        print("PASS split keeps its owner")

        let brokenRoot = root.appendingPathComponent("stale.json")
        try "not json".write(to: brokenRoot, atomically: true, encoding: .utf8)
        let stale = WorkspaceStore(fileURL: brokenRoot)
        let lost = projects[2].worktrees[0].terminals[0].id
        let staleWindow = WindowState(store: stale, selection: lost)
        stale.register(staleWindow, for: WindowSeed())
        try WorkspaceDisk.save(Workspace(folders: [], projects: [projects[0]], selection: nil), to: brokenRoot)
        stale.retryLoading()
        try require(staleWindow.selection.id != lost && staleWindow.persistedSelection != lost, "A window whose terminal disappeared after a reload is repaired like the other removal paths")
    }

    @MainActor static func benchmark(root: URL) throws {
        let terminals = (0..<40).map { _ in TerminalRecord(name: "T") }
        let projects = (0..<25).map { Project(url: root.appendingPathComponent("bench-\($0)"), terminals: terminals) }
        let file = root.appendingPathComponent("bench.json")
        try WorkspaceDisk.save(Workspace(folders: [], projects: projects, selection: nil), to: file)
        let baseline = residentMegabytes()
        let store = WorkspaceStore(fileURL: file)
        var memory: [Double] = []
        var windows: [WindowState] = []
        for count in 1...3 {
            let window = store.makeWindow(for: WindowSeed(terminalID: projects[count].worktrees[0].terminals[0].id))
            store.register(window, for: WindowSeed())
            windows.append(window)
            memory.append(residentMegabytes() - baseline)
        }
        let clock = ContinuousClock()
        var key = UUID()
        let ownership = clock.measure {
            var o = DisplayOwnership()
            let ids = windows.map(\.id)
            for round in 0..<20_000 {
                key = projects[round % 25].worktrees[0].terminals[round % 40].id
                o.show(key, in: ids[round % 3])
            }
        }
        let selection = clock.measure {
            for round in 0..<2_000 { windows[round % 3].selection.id = projects[round % 25].worktrees[0].terminals[round % 40].id }
        }
        let milliseconds = { (d: Duration) in Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15 }
        try require(milliseconds(ownership) < 500, "20,000 ownership updates stay under half a second")
        try require(milliseconds(selection) < 1000, "2,000 selections across three windows stay under a second")
        print(String(format: "PASS window benchmark: 20k ownership updates %.1f ms, 2k selections over 3 windows %.1f ms, memory with 1/2/3 windows +%.1f/+%.1f/+%.1f MB (store with 1,000 terminals included)",
                     milliseconds(ownership), milliseconds(selection), memory[0], memory[1], memory[2]))
    }
}
