import Foundation

enum PaneTests {
    static func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        guard condition() else { throw NSError(domain: "PaneTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "FAIL: " + message]) }
    }

    static func json(_ data: Data) throws -> NSObject {
        try JSONSerialization.jsonObject(with: data) as! NSObject
    }

    static func layoutFormats() throws {
        let a = UUID(), b = UUID(), splitID = UUID()
        let old = #"{"split":{"_0":"horizontal","_1":[{"terminal":{"_0":"\#(a)"}},{"terminal":{"_0":"\#(b)"}}],"id":"\#(splitID)"}}"#
        let decoded = try JSONDecoder().decode(TerminalLayout.self, from: Data(old.utf8))
        try require(decoded == .split(.horizontal, [.terminal(a), .terminal(b)], id: splitID), "A layout saved before panes decodes unchanged")
        let reencoded = try json(JSONEncoder().encode(decoded)), original = try json(Data(old.utf8))
        try require(reencoded == original, "Terminal layouts keep their original encoding")

        let diff = LayoutPane(content: .diff(DiffPane(path: "Sources/a.swift", isStaged: true)))
        let file = LayoutPane(content: .file(FilePane(path: "README.md")))
        let mixed = TerminalLayout.split(.horizontal, [.terminal(a), .split(.vertical, [.pane(diff), .pane(file)])])
        let reloaded = try JSONDecoder().decode(TerminalLayout.self, from: JSONEncoder().encode(mixed))
        try require(reloaded == mixed && reloaded.panes == [diff, file] && reloaded.terminalIDs == [a], "Diff and file panes round-trip")

        let unknownID = UUID()
        let future = #"{"split":{"_0":"vertical","_1":[{"terminal":{"_0":"\#(a)"}},{"pane":{"id":"\#(unknownID)","kind":"browser","version":3,"payload":{"url":"https://example.com","tags":[1,true,null,"x"],"size":{"w":2.5}}}}],"id":"\#(splitID)"}}"#
        let unknown = try JSONDecoder().decode(TerminalLayout.self, from: Data(future.utf8))
        guard case .unsupported(let placeholder) = unknown.pane(unknownID)?.content, placeholder.kind == "browser", placeholder.version == 3 else {
            throw NSError(domain: "PaneTests", code: 2, userInfo: [NSLocalizedDescriptionKey: "FAIL: An unknown pane kind decodes into a placeholder"])
        }
        let savedBack = try json(JSONEncoder().encode(unknown)), futureJSON = try json(Data(future.utf8))
        try require(savedBack == futureJSON, "An unknown pane is saved back untouched")
        try require(unknown.terminalIDs == [a] && unknown.leafIDs == [a, unknownID], "A placeholder takes part in the layout")

        let newerFile = #"{"pane":{"id":"\#(unknownID)","kind":"file","version":9,"payload":{"path":"a","anchor":4}}}"#
        guard case .unsupported = try JSONDecoder().decode(TerminalLayout.self, from: Data(newerFile.utf8)).pane(unknownID)?.content else {
            throw NSError(domain: "PaneTests", code: 3, userInfo: [NSLocalizedDescriptionKey: "FAIL: A known kind of a newer version is preserved as a placeholder"])
        }
        let brokenPayload = #"{"pane":{"id":"\#(unknownID)","kind":"file","version":1,"payload":{"nopath":1}}}"#
        guard case .unsupported = try JSONDecoder().decode(TerminalLayout.self, from: Data(brokenPayload.utf8)).pane(unknownID)?.content else {
            throw NSError(domain: "PaneTests", code: 4, userInfo: [NSLocalizedDescriptionKey: "FAIL: A malformed payload does not lose the layout"])
        }
        print("PASS pane layout formats")
    }

    static func layoutOperations() throws {
        let a = UUID(), b = UUID()
        let diff = LayoutPane(content: .diff(DiffPane(path: "x", isStaged: false)))
        let file = LayoutPane(content: .file(FilePane(path: "y")))
        let pair = TerminalLayout.split(.horizontal, [.terminal(a), .terminal(b)])
        let withDiff = pair.inserting(.pane(diff), beside: b, edge: .trailing)
        try require(withDiff ≈ .split(.horizontal, [.terminal(a), .terminal(b), .pane(diff)]) && withDiff.isGroup && withDiff.contains(diff.id),
                    "A pane is inserted beside a terminal like a terminal")
        let both = withDiff.inserting(.pane(file), beside: diff.id, edge: .bottom)
        try require(both ≈ .split(.horizontal, [.terminal(a), .terminal(b), .split(.vertical, [.pane(diff), .pane(file)])]), "A drop on a pane splits it")
        let moved = both.moving(diff.id, beside: a, edge: .leading)
        try require(moved ≈ .split(.horizontal, [.pane(diff), .terminal(a), .terminal(b), .pane(file)]), "A pane moves like a terminal")
        try require(both.removing(diff.id) ≈ .split(.horizontal, [.terminal(a), .terminal(b), .pane(file)]), "Closing a pane collapses its split")
        try require(both.removing(a)?.removing(b) ≈ .split(.vertical, [.pane(diff), .pane(file)]) && both.removing(a)?.removing(b)?.hasTerminal == false,
                    "Closing the last terminal leaves a layout without terminal")
        try require(both.withoutPanes ≈ pair && TerminalLayout.pane(diff).withoutPanes == nil && TerminalLayout.terminal(a).withoutPanes ≈ .terminal(a),
                    "The phone sees terminals only")
        try require(TerminalLayout.split(.horizontal, [.terminal(a), .pane(diff)]).withoutPanes ≈ .terminal(a), "A terminal beside panes alone becomes a plain terminal")
        try require(both.splitting(diff.id, with: UUID(), axis: .horizontal).leafIDs.count == both.leafIDs.count + 1, "A pane can be split with a new terminal")
        try require(PaneContent.file(FilePane(path: "docs/a.md")).title == "a.md" && FilePane(path: "/abs/a").url(in: "/root").path == "/abs/a"
                    && FilePane(path: "docs/a.md").url(in: "/root").path == "/root/docs/a.md"
                    && FilePane.path(of: URL(fileURLWithPath: "/root/docs/a.md"), in: "/root") == "docs/a.md"
                    && FilePane.path(of: URL(fileURLWithPath: "/rootless/a.md"), in: "/root") == "/rootless/a.md", "File pane paths are kept relative to the worktree")
        print("PASS pane layout operations")
    }

    static func benchmark() throws {
        let clock = ContinuousClock()
        var leaves: [TerminalLayout] = []
        for index in 0..<200 {
            leaves.append(index % 2 == 0 ? .terminal(UUID()) : .pane(LayoutPane(content: .file(FilePane(path: "dir/file\(index).md")))))
        }
        let columns = stride(from: 0, to: 200, by: 10).map { TerminalLayout.split(.vertical, Array(leaves[$0..<$0 + 10])) }
        let layout = TerminalLayout.split(.horizontal, columns)
        let ids = layout.leafIDs
        try require(ids.count == 200 && layout.panes.count == 100 && layout.terminalIDs.count == 100, "The benchmark layout holds 200 leaves")
        var encoded = Data()
        let encode = try clock.measure { encoded = try JSONEncoder().encode(layout) }
        var decoded = layout
        let decode = try clock.measure { decoded = try JSONDecoder().decode(TerminalLayout.self, from: encoded) }
        try require(decoded == layout, "The large layout round-trips")
        let split = clock.measure { for id in ids { _ = layout.splitting(id, with: UUID(), axis: .horizontal) } }
        let move = clock.measure { for index in 1..<ids.count { _ = layout.moving(ids[index], beside: ids[0], edge: .leading) } }
        let close = clock.measure { for id in ids { _ = layout.removing(id) } }
        print("BENCH 200 leaves: encode \(encode), decode \(decode) (\(encoded.count) bytes); 200 splits \(split); 199 moves \(move); 200 closes \(close)")
        try require(encode < .seconds(1) && decode < .seconds(1) && split < .seconds(2) && move < .seconds(5) && close < .seconds(2), "Layout operations stay fast on 200 panes")
        print("PASS pane benchmark")
    }

    @MainActor static func store(root: URL) async throws {
        let fm = FileManager.default
        let diskFile = root.appendingPathComponent("panes.json")
        let store = WorkspaceStore(fileURL: diskFile)
        let projectRoot = root.appendingPathComponent("panes-project")
        try fm.createDirectory(at: projectRoot, withIntermediateDirectories: true)
        let project = try store.addProject(projectRoot)
        let worktreeID = project.worktrees[0].id
        try require(!store.openPane(.file(FilePane(path: "a.md")), in: worktreeID) && store.errorMessage != nil, "A pane needs a terminal to sit beside, and says so")
        store.errorMessage = nil
        try store.addTerminal(projectID: project.id, worktreeID: worktreeID, select: true)
        let first = store.projects[0].worktrees[0].terminals[0].id
        let diff = PaneContent.diff(DiffPane(path: "a.swift", isStaged: false))
        try require(store.openPane(diff, in: worktreeID), "Open a diff pane")
        let layout = store.layout(for: first)
        let diffPane = layout.panes[0]
        try require(layout ≈ .split(.horizontal, [.terminal(first), .pane(diffPane)]) && store.focusedLayoutPane == diffPane.id && store.selection == first,
                    "A new pane opens to the right of the terminal and takes focus")
        try require(store.worktree(containing: diffPane.id) == nil && store.context(for: diffPane.id) == nil, "A pane is not a terminal and has no sidebar row")
        try require(store.openPane(diff, in: worktreeID) && store.layout(for: first).panes.count == 1, "Opening the same content again reuses the pane")
        let file = PaneContent.file(FilePane(path: "gone/missing.md"))
        try require(store.openPane(file, in: worktreeID) && store.layout(for: first).panes.count == 2, "A file opens next to the focused pane")
        let filePane = store.layout(for: first).panes.first { $0.content == file }!
        let second = try store.splitTerminal(first, axis: .vertical).terminal.id
        try require(store.layout(for: first).leafIDs.count == 4 && store.layout(for: second).panes.count == 2, "Splitting a terminal keeps the panes in its layout")

        let dragged = store.beginDragging(.file(FilePane(path: "dropped.txt")), in: worktreeID)
        try require(store.canMoveTerminal(dragged, beside: first) && !store.acceptsTerminalInsert(in: worktreeID), "A dragged file is accepted on a pane, not in the terminal list")
        store.endDragging()
        try require(store.moveTerminal(dragged, beside: first, edge: .top) && store.layout(for: first).pane(dragged)?.content == .file(FilePane(path: "dropped.txt")),
                    "Dropping a file on a pane half adds a pane")
        try require(store.moveTerminal(diffPane.id, beside: second, edge: .leading) && store.layout(for: first).leafIDs.count == 5, "A pane can be dragged onto a terminal")
        let foreignRoot = root.appendingPathComponent("panes-other")
        try fm.createDirectory(at: foreignRoot, withIntermediateDirectories: true)
        let other = try store.addProject(foreignRoot)
        try store.addTerminal(projectID: other.id, worktreeID: other.worktrees[0].id, select: false)
        let foreign = store.projects.first { $0.id == other.id }!.worktrees[0].terminals[0].id
        try require(!store.canMoveTerminal(diffPane.id, beside: foreign), "A pane cannot move to another worktree")

        store.closePane(filePane.id)
        try require(store.layout(for: first).pane(filePane.id) == nil && store.layout(for: first).leafIDs.count == 4, "Closing a pane keeps the terminals")
        try await store.flushPersistence()
        let reloaded = try WorkspaceDisk.load(from: diskFile)
        try require(reloaded == store.state && reloaded.projects[0].worktrees[0].layouts[0].panes.count == 2, "Panes persist and come back at launch")

        store.closeTerminal(second)
        try require(store.layout(for: first).panes.count == 2, "Panes stay while a terminal remains")
        store.closeTerminal(first)
        try require(store.worktree(containing: first) == nil && store.projects[0].worktrees[0].layouts.isEmpty, "Panes go with the last terminal of their layout")
        print("PASS panes in the store")

        let missing = TerminalLayout.split(.horizontal, [.terminal(UUID()), .pane(LayoutPane(content: filePaneMissing))])
        let restored = try JSONDecoder().decode(TerminalLayout.self, from: JSONEncoder().encode(missing))
        try require(restored == missing,
                    "A pane whose file is gone still loads: the view shows the empty state")
        print("PASS panes restore with missing files")
    }

    static let filePaneMissing = PaneContent.file(FilePane(path: "deleted/file.md"))
}
