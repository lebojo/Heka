#if os(macOS)
import Foundation
import Observation
import os

@MainActor @Observable final class LanguageServerClient {
    enum RequestError: LocalizedError {
        case unavailable(String)
        case timedOut

        var errorDescription: String? {
            switch self {
            case .unavailable(let message): message
            case .timedOut: String(localized: "The language server didn’t answer in time. It may still be indexing: try again in a moment.")
            }
        }
    }

    private struct Holder {
        let id: ObjectIdentifier
        let text: @MainActor () -> String
    }

    private struct Document {
        let languageID: String
        var holders: [Holder]
        var version = 1
        var isOpen = false

        @MainActor var text: String { holders.first?.text() ?? "" }
    }

    private(set) var lifecycle = LanguageServerLifecycle()

    @ObservationIgnored private var sendsFullText = false

    @ObservationIgnored private var connection: LanguageServerConnection?
    @ObservationIgnored private var startTask: Task<LanguageServerConnection, any Error>?
    @ObservationIgnored private var monitor: Task<Void, Never>?
    @ObservationIgnored private var idleTask: Task<Void, Never>?
    @ObservationIgnored private var documents: [URL: Document] = [:]

    let spec: LanguageServerSpec
    let root: URL

    private let launcher: any LanguageServerLaunching
    private let idleTimeout: Duration
    private let requestTimeout: Duration

    init(spec: LanguageServerSpec, root: URL, launcher: any LanguageServerLaunching = ProcessLanguageServerLauncher(),
         idleTimeout: Duration = .seconds(600), requestTimeout: Duration = .seconds(20)) {
        self.spec = spec
        self.root = root
        self.launcher = launcher
        self.idleTimeout = idleTimeout
        self.requestTimeout = requestTimeout
    }

    var isIdle: Bool { documents.isEmpty }

    func attach(_ url: URL, languageID: String, owner: ObjectIdentifier, text: @escaping @MainActor () -> String) {
        if documents[url] != nil {
            if documents[url]?.holders.contains(where: { $0.id == owner }) == false { documents[url]?.holders.append(Holder(id: owner, text: text)) }
            return
        }
        documents[url] = Document(languageID: languageID, holders: [Holder(id: owner, text: text)])
        if let connection { Task { await open(url, on: connection) } }
    }

    func detach(_ url: URL, owner: ObjectIdentifier) async {
        guard var document = documents[url], let index = document.holders.firstIndex(where: { $0.id == owner }) else { return }
        document.holders.remove(at: index)
        if !document.holders.isEmpty {
            documents[url] = document
            if index == 0, document.isOpen { await sendWholeDocument(url) }
            return
        }
        documents[url] = nil
        if document.isOpen, let connection { try? await connection.rpc.notify("textDocument/didClose", LSPMessages.didClose(url)) }
    }

    func isOpen(_ url: URL) -> Bool { documents[url]?.isOpen == true }

    @discardableResult func activate(_ url: URL, owner: ObjectIdentifier) async -> Bool {
        guard var document = documents[url], document.isOpen, let index = document.holders.firstIndex(where: { $0.id == owner }), index > 0 else { return false }
        document.holders.insert(document.holders.remove(at: index), at: 0)
        documents[url] = document
        await sendWholeDocument(url)
        return true
    }

    func didChange(_ url: URL, owner: ObjectIdentifier, range: LSPRange?, text: String) async {
        if await activate(url, owner: owner) { return }
        guard let connection, var document = documents[url], document.isOpen, document.holders.first?.id == owner else { return }
        document.version += 1
        documents[url] = document
        let whole = sendsFullText && range != nil
        try? await connection.rpc.notify("textDocument/didChange", LSPMessages.didChange(url, version: document.version, range: whole ? nil : range,
                                                                                        text: whole ? document.text : text))
    }

    private func sendWholeDocument(_ url: URL) async {
        guard let connection, var document = documents[url], document.isOpen else { return }
        document.version += 1
        documents[url] = document
        try? await connection.rpc.notify("textDocument/didChange", LSPMessages.didChange(url, version: document.version, range: nil, text: document.text))
    }

    func didSave(_ url: URL, owner: ObjectIdentifier) async {
        await activate(url, owner: owner)
        guard let connection, documents[url]?.isOpen == true, documents[url]?.holders.first?.id == owner else { return }
        try? await connection.rpc.notify("textDocument/didSave", LSPMessages.didSave(url))
    }

    func definition(of url: URL, at position: LSPPosition) async throws -> [LSPLocation] {
        LSPMessages.locations(from: try await request("textDocument/definition", LSPMessages.position(url, position)))
    }

    func references(of url: URL, at position: LSPPosition) async throws -> [LSPLocation] {
        LSPMessages.locations(from: try await request("textDocument/references", LSPMessages.position(url, position, includingDeclaration: true)))
    }

    func hover(at url: URL, _ position: LSPPosition) async throws -> String? {
        LSPMessages.hover(from: try await request("textDocument/hover", LSPMessages.position(url, position)))
    }

    func shutdown() async {
        await stop(.editorsClosed)
    }

    private func request(_ method: String, _ params: RuntimeJSON) async throws -> RuntimeJSON {
        let connection = try await connect()
        idleTask?.cancel()
        defer { armIdleTimer() }
        for url in Array(documents.keys) { await open(url, on: connection) }
        do {
            let result = try await Self.race(requestTimeout) { try await connection.rpc.request(method, params, timeout: nil) }
            apply(.responded)
            return result
        } catch RequestError.timedOut {
            apply(.requestTimedOut)
            throw RequestError.timedOut
        } catch let error as RuntimeRPCError {
            throw RequestError.unavailable(error.message)
        } catch AgentRuntimeError.exited(let diagnostic) {
            lost(connection)
            throw RequestError.unavailable(String(localized: "The \(spec.name) language server stopped. \(diagnostic ?? "")"))
        }
    }

    private func connect() async throws -> LanguageServerConnection {
        if let connection { return connection }
        if let startTask { return try await startTask.value }
        guard apply(.requested) == .launch else { throw RequestError.unavailable(stateMessage) }
        let task = Task { try await launchAndInitialize() }
        startTask = task
        defer { startTask = nil }
        return try await task.value
    }

    private func launchAndInitialize() async throws -> LanguageServerConnection {
        let connection: LanguageServerConnection
        do {
            connection = try await launcher.launch(spec, root: root)
        } catch LanguageServerLaunchError.missing {
            apply(.missing(spec.missingMessage))
            throw RequestError.unavailable(spec.missingMessage)
        } catch {
            let message = String(localized: "The \(spec.name) language server couldn’t start: \(error.localizedDescription)")
            apply(.startFailed(message))
            throw RequestError.unavailable(message)
        }
        monitor = Task { await watch(connection) }
        do {
            let result = try await Self.race(.seconds(60)) { try await connection.rpc.request("initialize", LSPMessages.initialize(root: self.root, processID: ProcessInfo.processInfo.processIdentifier), timeout: nil) }
            sendsFullText = LSPMessages.syncKind(from: result) == 1
            try await connection.rpc.notify("initialized", [:])
        } catch {
            monitor?.cancel()
            await connection.stop()
            let diagnostic = connection.diagnostic()
            let message = String(localized: "The \(spec.name) language server didn’t start. \(diagnostic.isEmpty ? error.localizedDescription : diagnostic)")
            apply(.startFailed(message))
            throw RequestError.unavailable(message)
        }
        guard !Task.isCancelled else {
            await connection.stop()
            throw CancellationError()
        }
        self.connection = connection
        apply(.started)
        for url in documents.keys { await open(url, on: connection) }
        return connection
    }

    private func open(_ url: URL, on connection: LanguageServerConnection) async {
        guard var document = documents[url], !document.isOpen else { return }
        document.isOpen = true
        documents[url] = document
        try? await connection.rpc.notify("textDocument/didOpen", LSPMessages.didOpen(url, languageID: document.languageID, version: document.version, text: document.text))
    }

    private func watch(_ connection: LanguageServerConnection) async {
        for await message in connection.rpc.incoming {
            switch message {
            case .request(let id, let method, let params):
                try? await answer(id, method: method, params: params, on: connection)
            case .notification(let method, let params):
                guard method == "$/progress", let progress = LSPMessages.progress(from: params) else { continue }
                switch progress {
                case .began(let title): apply(.progressBegan(title))
                case .ended: apply(.progressEnded)
                }
            }
        }
        guard !Task.isCancelled else { return }
        lost(connection)
    }

    private func lost(_ connection: LanguageServerConnection) {
        guard self.connection?.processIdentifier == connection.processIdentifier else { return }
        self.connection = nil
        idleTask?.cancel()
        for url in documents.keys { documents[url]?.isOpen = false }
        apply(.exited(connection.diagnostic()))
        Task { await connection.stop() }
    }

    private func answer(_ id: RuntimeJSON, method: String, params: RuntimeJSON, on connection: LanguageServerConnection) async throws {
        switch method {
        case "window/workDoneProgress/create", "client/registerCapability", "client/unregisterCapability":
            try await connection.rpc.respond(to: id, result: .null)
        case "workspace/configuration":
            try await connection.rpc.respond(to: id, result: .array((params["items"]?.array ?? []).map { _ in .null }))
        case "workspace/workspaceFolders":
            try await connection.rpc.respond(to: id, result: [["uri": .string(LSPMessages.uri(root)), "name": .string(root.lastPathComponent)]])
        case "workspace/applyEdit":
            try await connection.rpc.respond(to: id, result: ["applied": false])
        default:
            try await connection.rpc.respond(to: id, error: RuntimeRPCError(code: -32601, message: "Method not supported by Heka"))
        }
    }

    private func stop(_ event: LanguageServerLifecycle.Event) async {
        idleTask?.cancel()
        startTask?.cancel()
        guard apply(event) == .shutdown, let connection else { return }
        self.connection = nil
        monitor?.cancel()
        for url in documents.keys { documents[url]?.isOpen = false }
        _ = try? await Self.race(.seconds(3)) { try await connection.rpc.request("shutdown", .null, timeout: nil) }
        try? await connection.rpc.notify("exit")
        await connection.stop()
    }

    private func armIdleTimer() {
        idleTask?.cancel()
        let timeout = idleTimeout
        idleTask = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            await self?.stop(.idleTimeout)
        }
    }

    @discardableResult
    private func apply(_ event: LanguageServerLifecycle.Event) -> LanguageServerLifecycle.Action {
        lifecycle.handle(event)
    }

    private var stateMessage: String {
        switch lifecycle.state {
        case .unavailable(let message), .failed(let message): message
        default: String(localized: "The language server isn’t available.")
        }
    }

    private nonisolated static func race<T: Sendable>(_ timeout: Duration, _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
        let once = OSAllocatedUnfairLock(initialState: false)
        return try await withCheckedThrowingContinuation { continuation in
            @Sendable func finish(_ result: Result<T, any Error>) {
                guard once.withLock({ let first = !$0; $0 = true; return first }) else { return }
                continuation.resume(with: result)
            }
            Task {
                do { finish(.success(try await operation())) } catch { finish(.failure(error)) }
            }
            Task {
                try? await Task.sleep(for: timeout)
                finish(.failure(RequestError.timedOut))
            }
        }
    }
}
#endif
