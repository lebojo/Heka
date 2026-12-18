import Foundation
import os

final class FakeServer: @unchecked Sendable {
    struct Sent: Sendable {
        let method: String?
        let params: RuntimeJSON
        let id: RuntimeJSON?
    }

    private let state = OSAllocatedUnfairLock(initialState: (sent: [Sent](), decoder: RuntimeFrameDecoder(framing: .contentLength), stopped: 0))
    private let answers = OSAllocatedUnfairLock<[String: RuntimeJSON]>(initialState: [:])
    private let silent = OSAllocatedUnfairLock<Set<String>>(initialState: [])
    nonisolated(unsafe) var rpc: RuntimeRPC?
    nonisolated(unsafe) var exitDiagnostic = ""

    var sent: [Sent] { state.withLock { $0.sent } }
    var methods: [String] { sent.compactMap(\.method) }
    var stopped: Int { state.withLock { $0.stopped } }

    func answer(_ method: String, with result: RuntimeJSON) { answers.withLock { $0[method] = result } }
    func ignore(_ method: String) { silent.withLock { _ = $0.insert(method) } }
    func serve(_ method: String) { silent.withLock { _ = $0.remove(method) } }

    func receive(_ data: Data) {
        let frames = state.withLock { try? $0.decoder.append(data) } ?? []
        for frame in frames {
            guard let message = try? RuntimeJSON(data: frame) else { continue }
            let sent = Sent(method: message["method"]?.string, params: message["params"] ?? .null, id: message["id"])
            state.withLock { $0.sent.append(sent) }
            guard let method = sent.method, let id = sent.id, !silent.withLock({ $0.contains(method) }) else { continue }
            let result = answers.withLock { $0[method] } ?? .null
            push(["jsonrpc": "2.0", "id": id, "result": result])
        }
    }

    func push(_ message: RuntimeJSON) {
        guard let rpc, let data = try? message.data() else { return }
        Task { await rpc.receive(data) }
    }

    func crash(_ diagnostic: String) {
        exitDiagnostic = diagnostic
        guard let rpc else { return }
        Task { await rpc.close(AgentRuntimeError.exited(diagnostic)) }
    }

    func markStopped() { state.withLock { $0.stopped += 1 } }
}

final class FakeLauncher: LanguageServerLaunching, @unchecked Sendable {
    private let launches = OSAllocatedUnfairLock(initialState: [FakeServer]())
    nonisolated(unsafe) var missing = false
    let make: @Sendable () -> FakeServer

    init(make: @escaping @Sendable () -> FakeServer) { self.make = make }

    var servers: [FakeServer] { launches.withLock { $0 } }

    func launch(_ spec: LanguageServerSpec, root: URL) async throws -> LanguageServerConnection {
        if missing { throw LanguageServerLaunchError.missing }
        let server = make()
        let rpc = RuntimeRPC(framing: .contentLength, versionField: true) { server.receive($0) }
        server.rpc = rpc
        launches.withLock { $0.append(server) }
        return LanguageServerConnection(rpc: rpc, processIdentifier: 4242, diagnostic: { server.exitDiagnostic },
                                        stop: { server.markStopped(); await rpc.close(AgentRuntimeError.exited(nil)) })
    }
}

@main struct LanguageServerTests {
    static func require(_ value: @autoclosure () -> Bool, _ message: String) throws {
        if !value() { throw NSError(domain: "FAIL: " + message, code: 1) }
    }

    static func eventually(_ message: String, _ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<300 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw NSError(domain: "FAIL: timed out waiting for " + message, code: 1)
    }

    @MainActor static func main() async throws {
        setvbuf(stdout, nil, _IOLBF, 0)
        try positions()
        try framing()
        try messages()
        try lifecycle()
        try permissions()
        try await client()
        try await crashes()
        try await timeoutsAndIdle()
        try await sharedDocuments()
        try await retirement()
        try await fullSync()
        try await processes()
    }

    static func permissions() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "lsp-permissions-\(UUID().uuidString)")
        let link = root.deletingLastPathComponent().appending(path: "lsp-link-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: link) }
        var permissions = LanguageServerPermissions()
        try require(permissions.isEmpty && !permissions.allows(root), "No project is allowed by default")
        permissions.allow(root)
        try require(permissions.allows(root) && permissions.allows(link) && permissions.allows(root.appending(path: ".")),
                    "A project is allowed once, whatever the path leading to it")
        try require(!permissions.allows(root.appending(path: "sub")) && !permissions.allows(root.deletingLastPathComponent()),
                    "A sibling, a parent or a worktree folder of another path stays unallowed")
        let decoded = try JSONDecoder().decode(LanguageServerPermissions.self, from: JSONEncoder().encode(permissions))
        try require(decoded == permissions && decoded.allows(root), "Allowed projects survive a relaunch")
        permissions.allow(link)
        try require(permissions.projects.count == 1, "Allowing a project twice stores it once")
        permissions.revokeAll()
        try require(permissions.isEmpty && !permissions.allows(root), "Reset forgets every project")
        try require(LanguageServerSpec.of(EditorLanguage.of(URL(fileURLWithPath: "/a.py"))!)?.commandNames == "pyright-langserver / pylsp", "The prompt names the commands that may start")
        print("PASS language server permissions")
    }

    static func positions() throws {
        let text = "a😀b\nsecond\r\nthird" as NSString
        let index = LineIndex(text)
        try require(index.position(at: 0) == LSPPosition(line: 0, character: 0), "start of file")
        try require(index.position(at: 3) == LSPPosition(line: 0, character: 3), "an emoji counts for two UTF-16 units")
        try require(index.position(at: 5) == LSPPosition(line: 1, character: 0), "the start of the second line")
        try require(index.position(at: text.length) == LSPPosition(line: 2, character: 5), "end of file")
        try require(index.offset(of: LSPPosition(line: 0, character: 3), length: text.length) == 3, "round trip after an emoji")
        try require(index.offset(of: LSPPosition(line: 0, character: 99), length: text.length) == 4, "a column past the end stops before the line break")
        try require(index.offset(of: LSPPosition(line: 9, character: 0), length: text.length) == text.length, "a line past the end clamps to the end")
        try require(index.offset(of: LSPPosition(line: 2, character: 99), length: text.length) == text.length, "the last line clamps to the end")
        try require(index.offset(of: LSPPosition(line: -1, character: 0), length: text.length) == 0, "a negative line clamps to the start")
        let crlf = LineIndex("a\r\nb" as NSString)
        try require(crlf.position(at: 3) == LSPPosition(line: 1, character: 0) && crlf.offset(of: LSPPosition(line: 1, character: 0), length: 4) == 3, "CRLF documents keep line numbers")
        let url = URL(fileURLWithPath: "/tmp/with space/é.swift")
        try require(LSPMessages.url(fromURI: LSPMessages.uri(url))?.path == url.path, "File URIs round trip with spaces and accents")
        try require(LSPMessages.url(fromURI: "https://example.com/a.swift") == nil, "Only file URIs are accepted")
        print("PASS LSP position encoding")
    }

    static func framing() throws {
        var decoder = RuntimeFrameDecoder(framing: .contentLength)
        let body = Data(#"{"jsonrpc":"2.0","method":"é😀"}"#.utf8)
        let frame = RuntimeFraming.contentLength.encode(body)
        var frames = try decoder.append(frame.prefix(10))
        frames += try decoder.append(frame.dropFirst(10).prefix(25))
        try require(frames.isEmpty, "A partial frame waits for the rest")
        frames += try decoder.append(frame.dropFirst(35) + frame)
        try require(frames == [body, body], "Frames split anywhere, or glued together, decode with byte lengths")
        var bad = RuntimeFrameDecoder(framing: .contentLength)
        do { _ = try bad.append(Data("Content-Type: x\r\n\r\n{}".utf8)); throw NSError(domain: "FAIL: header without length accepted", code: 1) }
        catch RuntimeFrameDecoder.DecodeError.malformedHeader {}
        print("PASS LSP framing")
    }

    static func messages() throws {
        let uri = "file:///tmp/a.swift"
        let range: RuntimeJSON = ["start": ["line": 1, "character": 2], "end": ["line": 1, "character": 5]]
        let one = LSPMessages.locations(from: ["uri": .string(uri), "range": range])
        try require(one.count == 1 && one[0].range.start == LSPPosition(line: 1, character: 2) && one[0].url.path == "/tmp/a.swift", "A single Location")
        let many = LSPMessages.locations(from: [["uri": .string(uri), "range": range], ["uri": "file:///tmp/b.swift", "range": range]])
        try require(many.count == 2, "A Location array")
        let links = LSPMessages.locations(from: [["targetUri": .string(uri), "targetRange": range, "targetSelectionRange": ["start": ["line": 7, "character": 0], "end": ["line": 7, "character": 3]]]])
        try require(links.first?.range.start.line == 7, "LocationLinks use their selection range")
        try require(LSPMessages.locations(from: .null).isEmpty && LSPMessages.locations(from: [["uri": "https://x/y", "range": range]]).isEmpty
                    && LSPMessages.locations(from: [["uri": .string(uri)]]).isEmpty, "Null, remote and malformed locations are dropped")
        try require(LSPMessages.hover(from: ["contents": ["kind": "markdown", "value": "**bold**"]]) == "**bold**", "Markup hover")
        try require(LSPMessages.hover(from: ["contents": "plain"]) == "plain", "String hover")
        try require(LSPMessages.hover(from: ["contents": [["language": "swift", "value": "let a"], "text"]]) == "```swift\nlet a\n```\n\ntext", "MarkedString array hover")
        try require(LSPMessages.hover(from: .null) == nil && LSPMessages.hover(from: ["contents": ""]) == nil, "Empty hover")
        let change = LSPMessages.didChange(URL(fileURLWithPath: "/tmp/a.swift"), version: 3, range: LSPRange(start: LSPPosition(line: 0, character: 1), end: LSPPosition(line: 0, character: 2)), text: "x")
        try require(change["contentChanges"]?[0]?["range"]?["end"]?["character"]?.int == 2 && change["textDocument"]?["version"]?.int == 3, "Incremental change params")
        try require(LSPMessages.didChange(URL(fileURLWithPath: "/tmp/a.swift"), version: 4, range: nil, text: "all")["contentChanges"]?[0]?["range"] == nil, "A full change has no range")
        try require(LSPMessages.progress(from: ["value": ["kind": "begin", "title": "Indexing"]]) == .began("Indexing") && LSPMessages.progress(from: ["value": ["kind": "end"]]) == .ended
                    && LSPMessages.progress(from: ["value": ["kind": "report"]]) == nil, "Progress notifications")
        try require(LanguageServerSpec.of(EditorLanguage.of(URL(fileURLWithPath: "/a.tsx"))!)?.id == "typescript" && LanguageServerSpec.of(EditorLanguage.of(URL(fileURLWithPath: "/a.json"))!) == nil
                    && LanguageServerSpec.of(EditorLanguage.of(URL(fileURLWithPath: "/a.mm"))!)?.id == "clangd", "The server table follows the language")
        print("PASS LSP messages")
    }

    static func lifecycle() throws {
        var machine = LanguageServerLifecycle()
        try require(machine.handle(.requested) == .launch && machine.state == .starting, "The first request launches the server")
        try require(machine.handle(.requested) == .none, "A request while starting does not launch twice")
        _ = machine.handle(.started)
        try require(machine.state == .ready, "Started means ready")
        _ = machine.handle(.progressBegan("Indexing")); _ = machine.handle(.progressBegan("Other"))
        _ = machine.handle(.progressEnded)
        try require(machine.state == .indexing("Other"), "Indexing lasts until every progress ended")
        _ = machine.handle(.progressEnded)
        try require(machine.state == .ready, "Back to ready")
        _ = machine.handle(.requestTimedOut)
        try require(machine.state == .timedOut, "A timeout is shown")
        _ = machine.handle(.responded)
        try require(machine.state == .ready, "An answer clears the timeout")
        _ = machine.handle(.exited("boom"))
        try require(machine.state == .crashed("boom") && !machine.isRunning, "A crash is reported with its diagnostic")
        try require(machine.handle(.requested) == .launch, "The next request restarts it")
        _ = machine.handle(.started); _ = machine.handle(.exited("")); _ = machine.handle(.requested); _ = machine.handle(.started)
        _ = machine.handle(.exited("again")); _ = machine.handle(.requested); _ = machine.handle(.started)
        if case .failed = machine.state { throw NSError(domain: "FAIL: failed too early", code: 1) }
        _ = machine.handle(.exited("last"))
        guard case .failed = machine.state else { throw NSError(domain: "FAIL: no failure after \(LanguageServerLifecycle.maximumRestarts) restarts", code: 1) }
        try require(machine.handle(.requested) == .none, "A failed server is not restarted")
        var healthy = LanguageServerLifecycle()
        let begin = Date()
        for round in 0..<(LanguageServerLifecycle.maximumRestarts + 2) {
            let start = begin.addingTimeInterval(Double(round) * (LanguageServerLifecycle.healthyPeriod + 60))
            _ = healthy.handle(.requested, now: start); _ = healthy.handle(.started, now: start)
            _ = healthy.handle(.exited("after a long run"), now: start.addingTimeInterval(LanguageServerLifecycle.healthyPeriod + 1))
        }
        try require(healthy.restarts == 1 && healthy.state == .crashed("after a long run"), "Crashes spread over healthy periods never add up to a permanent failure")
        var idle = LanguageServerLifecycle()
        _ = idle.handle(.requested); _ = idle.handle(.started)
        try require(idle.handle(.idleTimeout) == .shutdown && idle.state == .idle, "Idle servers shut down")
        try require(idle.handle(.exited("late")) == .none && idle.state == .idle && idle.restarts == 0, "An exit after a shutdown is not a crash")
        try require(idle.handle(.requested) == .launch, "Idle servers start again on demand")
        var gone = LanguageServerLifecycle()
        _ = gone.handle(.requested)
        _ = gone.handle(.missing("install it"))
        try require(gone.state == .unavailable("install it") && gone.handle(.requested) == .none, "A missing server is final")
        var closing = LanguageServerLifecycle()
        _ = closing.handle(.requested); _ = closing.handle(.started)
        try require(closing.handle(.editorsClosed) == .shutdown, "Closing the last editor shuts the server down")
        print("PASS language server lifecycle")
    }

    @MainActor static func make(idle: Duration = .seconds(600), timeout: Duration = .seconds(5),
                                configure: @escaping @Sendable (FakeServer) -> Void = { _ in }) -> (LanguageServerClient, FakeLauncher) {
        let launcher = FakeLauncher { let server = FakeServer(); configure(server); return server }
        let spec = LanguageServerSpec.of(EditorLanguage.of(URL(fileURLWithPath: "/a.swift"))!)!
        return (LanguageServerClient(spec: spec, root: URL(fileURLWithPath: "/tmp/project"), launcher: launcher, idleTimeout: idle, requestTimeout: timeout), launcher)
    }

    static let editor = ObjectIdentifier(FakeServer.self)
    static let other = ObjectIdentifier(FakeLauncher.self)

    static let location: RuntimeJSON = ["uri": "file:///tmp/project/B.swift", "range": ["start": ["line": 3, "character": 4], "end": ["line": 3, "character": 9]]]

    @MainActor static func client() async throws {
        let file = URL(fileURLWithPath: "/tmp/project/A.swift")
        let (client, launcher) = make { $0.answer("textDocument/definition", with: [location]) }
        let text = "let a = b"
        client.attach(file, languageID: "swift", owner: editor) { text }
        await client.didChange(file, owner: editor, range: nil, text: "ignored")
        try require(launcher.servers.isEmpty && client.lifecycle.state == .idle, "Nothing starts until the first request")
        let found = try await client.definition(of: file, at: LSPPosition(line: 0, character: 8))
        try require(found.count == 1 && found[0].range.start == LSPPosition(line: 3, character: 4), "The definition comes back")
        let server = launcher.servers[0]
        try require(server.methods == ["initialize", "initialized", "textDocument/didOpen", "textDocument/definition"], "Handshake, then the open document, then the request: \(server.methods)")
        try require(server.sent[2].params["textDocument"]?["text"]?.string == "let a = b" && client.lifecycle.state == .ready, "The server gets the current text")
        await client.didChange(file, owner: editor, range: LSPRange(start: LSPPosition(line: 0, character: 9), end: LSPPosition(line: 0, character: 9)), text: "b")
        let change = server.sent.last
        try require(change?.method == "textDocument/didChange" && change?.params["textDocument"]?["version"]?.int == 2 && change?.params["contentChanges"]?[0]?["text"]?.string == "b", "Edits are sent incrementally")
        await client.didSave(file, owner: editor)
        try require(server.methods.last == "textDocument/didSave", "Saving is announced")
        server.push(["jsonrpc": "2.0", "id": 77, "method": "window/workDoneProgress/create", "params": ["token": "t"]])
        server.push(["jsonrpc": "2.0", "method": "$/progress", "params": ["token": "t", "value": ["kind": "begin", "title": "Indexing"]]])
        try await eventually("indexing") { client.lifecycle.state == .indexing("Indexing") }
        try await eventually("the progress answer") { server.sent.contains { $0.method == nil && $0.id == 77 } }
        server.push(["jsonrpc": "2.0", "method": "$/progress", "params": ["token": "t", "value": ["kind": "end"]]])
        try await eventually("ready") { client.lifecycle.state == .ready }
        server.push(["jsonrpc": "2.0", "id": 78, "method": "workspace/unknown", "params": .null])
        try await eventually("the unknown method answer") { server.sent.contains { $0.method == nil && $0.id == 78 } }
        await client.detach(file, owner: editor)
        try require(client.isIdle && server.stopped == 0, "Closing a document leaves the retirement to the server pool")
        await client.shutdown()
        try await eventually("shutdown") { server.methods.suffix(2) == ["shutdown", "exit"] && server.stopped == 1 }
        try require(client.lifecycle.state == .idle, "Shutting a client down stops the server")
        print("PASS language server client over a fake transport")
    }

    @MainActor static func crashes() async throws {
        let file = URL(fileURLWithPath: "/tmp/project/A.swift")
        let (client, launcher) = make { $0.answer("textDocument/hover", with: ["contents": "doc"]) }
        client.attach(file, languageID: "swift", owner: editor) { "x" }
        _ = try await client.hover(at: file, LSPPosition(line: 0, character: 0))
        launcher.servers[0].crash("segfault")
        try await eventually("the crash") { client.lifecycle.state == .crashed("segfault") }
        let doc = try await client.hover(at: file, LSPPosition(line: 0, character: 0))
        try require(doc == "doc" && launcher.servers.count == 2 && launcher.servers[1].methods.contains("textDocument/didOpen"), "A crashed server restarts on demand and reopens its documents")
        for round in 1...LanguageServerLifecycle.maximumRestarts {
            launcher.servers.last?.crash("again \(round)")
            try await eventually("crash \(round)") {
                if case .crashed = client.lifecycle.state { return true }
                if case .failed = client.lifecycle.state { return true }
                return false
            }
            if case .failed = client.lifecycle.state { break }
            _ = try? await client.hover(at: file, LSPPosition(line: 0, character: 0))
        }
        guard case .failed = client.lifecycle.state else { throw NSError(domain: "FAIL: the crash loop is not stopped", code: 1) }
        let launches = launcher.servers.count
        do { _ = try await client.hover(at: file, LSPPosition(line: 0, character: 0)); throw NSError(domain: "FAIL: a failed server answered", code: 1) }
        catch is LanguageServerClient.RequestError {}
        try require(launcher.servers.count == launches, "A failed server is not relaunched")
        let (absent, missing) = make()
        missing.missing = true
        absent.attach(file, languageID: "swift", owner: editor) { "x" }
        do { _ = try await absent.definition(of: file, at: LSPPosition(line: 0, character: 0)); throw NSError(domain: "FAIL: missing server answered", code: 1) }
        catch let error as LanguageServerClient.RequestError {
            try require(error.localizedDescription.contains("No language server found for Swift") && error.localizedDescription.contains("sourcekit-lsp"), "The missing server names what to install: \(error.localizedDescription)")
        }
        try require(absent.lifecycle.state == .unavailable(LanguageServerSpec.of(EditorLanguage.of(URL(fileURLWithPath: "/a.swift"))!)!.missingMessage), "The state carries the message")
        print("PASS language server crashes and missing servers")
    }

    @MainActor static func timeoutsAndIdle() async throws {
        let file = URL(fileURLWithPath: "/tmp/project/A.swift")
        let (slow, slowLauncher) = make(timeout: .milliseconds(150)) { $0.answer("textDocument/hover", with: ["contents": "late"]) }
        slow.attach(file, languageID: "swift", owner: editor) { "x" }
        _ = try await slow.hover(at: file, LSPPosition(line: 0, character: 0))
        slowLauncher.servers[0].ignore("textDocument/hover")
        do { _ = try await slow.hover(at: file, LSPPosition(line: 0, character: 0)); throw NSError(domain: "FAIL: a silent server answered", code: 1) }
        catch LanguageServerClient.RequestError.timedOut {}
        try require(slow.lifecycle.state == .timedOut, "A timeout is visible in the state")
        slowLauncher.servers[0].serve("textDocument/hover")
        _ = try await slow.hover(at: file, LSPPosition(line: 0, character: 0))
        try require(slow.lifecycle.state == .ready, "The next answer clears it")
        let (idle, idleLauncher) = make(idle: .milliseconds(150))
        idle.attach(file, languageID: "swift", owner: editor) { "x" }
        _ = try await idle.definition(of: file, at: LSPPosition(line: 0, character: 0))
        try await eventually("the idle shutdown") { idle.lifecycle.state == .idle && idleLauncher.servers[0].stopped == 1 }
        try require(idleLauncher.servers[0].methods.suffix(2) == ["shutdown", "exit"], "The idle server is shut down politely")
        _ = try await idle.definition(of: file, at: LSPPosition(line: 0, character: 0))
        try require(idleLauncher.servers.count == 2 && idleLauncher.servers[1].methods.contains("textDocument/didOpen"), "A new request restarts it with the open documents")
        await idle.shutdown()
        print("PASS language server timeouts and idle shutdown")
    }

    @MainActor static func sharedDocuments() async throws {
        let file = URL(fileURLWithPath: "/tmp/project/A.swift")
        let (client, launcher) = make { $0.answer("textDocument/definition", with: [location]) }
        client.attach(file, languageID: "swift", owner: editor) { "window" }
        client.attach(file, languageID: "swift", owner: other) { "pane" }
        _ = try await client.definition(of: file, at: LSPPosition(line: 0, character: 0))
        let server = launcher.servers[0]
        try require(launcher.servers.count == 1 && server.sent[2].params["textDocument"]?["text"]?.string == "window", "Two editors of one file share one server and the first one's document")
        let range = LSPRange(start: LSPPosition(line: 0, character: 0), end: LSPPosition(line: 0, character: 0))
        await client.didChange(file, owner: other, range: range, text: "ignored")
        try require(server.methods.last == "textDocument/didChange" && server.sent.last?.params["contentChanges"]?[0]?["text"]?.string == "pane" && server.sent.last?.params["contentChanges"]?[0]?["range"] == nil,
                    "An editor that changes the file takes over the document and resyncs its whole text")
        await client.didChange(file, owner: editor, range: range, text: "x")
        try require(server.methods.last == "textDocument/didChange" && server.sent.last?.params["contentChanges"]?[0]?["text"]?.string == "window", "The other editor takes it back with its own text")
        await client.didChange(file, owner: editor, range: range, text: "x")
        try require(server.sent.last?.params["contentChanges"]?[0]?["range"] != nil, "The owner's changes are then sent as ranges")
        _ = try await client.definition(of: file, at: LSPPosition(line: 0, character: 0))
        await client.activate(file, owner: other)
        try require(server.sent.last?.params["contentChanges"]?[0]?["text"]?.string == "pane", "A request from the second editor first syncs its own text")
        await client.activate(file, owner: editor)
        await client.detach(file, owner: editor)
        try require(!client.isIdle && server.stopped == 0 && client.lifecycle.state == .ready, "Closing one of two editors keeps the server")
        try require(server.sent.last?.params["contentChanges"]?[0]?["text"]?.string == "pane" && server.sent.last?.params["contentChanges"]?[0]?["range"] == nil,
                    "The remaining editor becomes the owner and resyncs the whole text")
        await client.detach(file, owner: other)
        try require(client.isIdle, "The last editor leaves no document")
        print("PASS language server documents shared by several editors")
    }

    @MainActor static func fullSync() async throws {
        let file = URL(fileURLWithPath: "/tmp/project/A.swift")
        let (client, launcher) = make {
            $0.answer("initialize", with: ["capabilities": ["textDocumentSync": 1]])
            $0.answer("textDocument/definition", with: [location])
        }
        client.attach(file, languageID: "swift", owner: editor) { "whole file" }
        _ = try await client.definition(of: file, at: LSPPosition(line: 0, character: 0))
        await client.didChange(file, owner: editor, range: LSPRange(start: LSPPosition(line: 0, character: 0), end: LSPPosition(line: 0, character: 0)), text: "x")
        let change = launcher.servers[0].sent.last
        try require(change?.params["contentChanges"]?[0]?["text"]?.string == "whole file" && change?.params["contentChanges"]?[0]?["range"] == nil,
                    "A server that only supports full sync gets the whole document")
        await client.shutdown()
        print("PASS language server honours the sync kind")
    }

    @MainActor static func retirement() async throws {
        let file = URL(fileURLWithPath: "/tmp/project/A.swift")
        let root = URL(fileURLWithPath: "/tmp/project")
        let spec = LanguageServerSpec.of(EditorLanguage.of(file)!)!
        let launcher = FakeLauncher { let server = FakeServer(); server.answer("textDocument/definition", with: [location]); return server }
        let pool = LanguageServers(grace: .milliseconds(300), launcher: launcher)
        try require(!pool.hasClient(for: spec, root: root), "Nothing exists until an editor asks")
        let first = pool.client(for: spec, root: root)
        try require(pool.client(for: spec, root: root) === first, "A worktree and language share one client")
        first.attach(file, languageID: "swift", owner: editor) { "x" }
        _ = try await first.definition(of: file, at: LSPPosition(line: 0, character: 0))
        await first.detach(file, owner: editor)
        pool.release(first)
        try await Task.sleep(for: .milliseconds(100))
        let second = pool.client(for: spec, root: root)
        try require(second === first && launcher.servers[0].stopped == 0, "An editor that opens within the grace period keeps the running server")
        second.attach(file, languageID: "swift", owner: editor) { "x" }
        await second.detach(file, owner: editor)
        pool.release(second)
        try await eventually("the last editor stops the server") { launcher.servers[0].stopped == 1 && !pool.hasClient(for: spec, root: root) }
        try require(pool.client(for: spec, root: root) !== first, "A retired client is replaced by a new one")
        let other = pool.client(for: spec, root: URL(fileURLWithPath: "/tmp/other"))
        try require(other !== first, "Another worktree gets its own client")
        pool.terminateAll()
        print("PASS language server pool retires idle clients after a grace period")
    }

    static func processes() async throws {
        let suite = "heka-language-server-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let shell = RuntimeExecutable(path: "/bin/sh", searchPath: nil)
        let stubborn = try RuntimeProcess(executable: shell, arguments: ["-c", "trap '' TERM INT HUP; while true; do sleep 1; done"], directory: "/tmp")
        let pid = stubborn.processIdentifier
        LanguageServerRegistry.register(pid, defaults: defaults)
        try require(LanguageServerRegistry.entries(defaults).map(\.pid) == [pid], "A started server is registered")
        stubborn.closeInput()
        try await Task.sleep(for: .milliseconds(300))
        try require(stubborn.isRunning, "Closing stdin does not stop every server")
        LanguageServerRegistry.killAll(grace: .milliseconds(200), defaults: defaults)
        try await Task.sleep(for: .milliseconds(300))
        try require(!stubborn.isRunning && LanguageServerRegistry.entries(defaults).isEmpty, "Quitting terminates a server that ignores SIGTERM and SIGHUP")

        let foreign = try RuntimeProcess(executable: shell, arguments: ["-c", "sleep 300"], directory: "/tmp")
        defaults.set(try JSONEncoder().encode([LanguageServerRegistry.Entry(pid: foreign.processIdentifier,
                                                                              started: LanguageServerRegistry.startTime(of: foreign.processIdentifier) ?? 0, owner: 1)]),
                     forKey: LanguageServerRegistry.defaultsKey)
        LanguageServerRegistry.killAll(grace: .milliseconds(100), defaults: defaults)
        try require(foreign.isRunning, "Quitting leaves the servers of another Heka instance alone")
        await foreign.stop(grace: .milliseconds(100))
        defaults.removeObject(forKey: LanguageServerRegistry.defaultsKey)

        let launcher = try RuntimeProcess(executable: shell, arguments: ["-c", "trap '' TERM; sleep 300 & echo $!"], directory: "/tmp")
        var output = Data()
        for await chunk in launcher.output { output.append(chunk); if output.contains(10) { break } }
        let orphan = Int32(String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        try require(orphan > 0, "The fake server printed its pid")
        LanguageServerRegistry.register(orphan, defaults: defaults)
        launcher.closeInput()
        await launcher.stop(grace: .milliseconds(200))
        try await Task.sleep(for: .milliseconds(300))
        try require(LanguageServerRegistry.startTime(of: orphan) != nil, "The orphan outlives its parent")
        LanguageServerRegistry.reapOrphans(grace: .milliseconds(300), defaults: defaults)
        try require(LanguageServerRegistry.startTime(of: orphan) == nil && LanguageServerRegistry.entries(defaults).isEmpty, "The next session reaps a server left by a crash")
        let alive = try RuntimeProcess(executable: shell, arguments: ["-c", "sleep 300"], directory: "/tmp")
        LanguageServerRegistry.register(alive.processIdentifier, defaults: defaults)
        LanguageServerRegistry.reapOrphans(grace: .milliseconds(100), defaults: defaults)
        try require(alive.isRunning, "A server that still has its parent is left alone")
        await alive.stop(grace: .milliseconds(100))
        print("PASS language server processes are terminated on quit and after a crash")
    }
}
