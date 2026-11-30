import Foundation

enum CodexRuntimeInbound: Equatable, Sendable {
    case message(RuntimeRPCMessage)
    case closed(String?)
}

struct CodexRuntimeAddress: Equatable, Sendable {
    let executable: RuntimeExecutable
    let socketPath: String

    var remote: String { "unix://\(socketPath)" }
}

actor CodexRuntimeServer {
    static let shared = CodexRuntimeServer()

    private struct Connection {
        let rpc: RuntimeRPC
        let process: RuntimeProcess
        let socket: CodexRuntimeSocket
        let address: CodexRuntimeAddress
        let generation: Int
        let version: String?
    }

    private static let orphanLimit = 256
    private static let orphanThreads = 16
    private static let maximumSocketPath = 103

    private static let watchdog = """
        "$0" app-server --listen "$1" & child=$!
        trap 'kill -TERM "$child" 2>/dev/null; wait "$child"; exit 0' INT TERM
        while read -r _; do :; done
        kill -TERM "$child" 2>/dev/null
        wait "$child"
        """

    private let socketPath: String
    private var connection: Connection?
    private var connecting: Task<Connection, Error>?
    private var generation = 0
    private var routes: [String: AsyncStream<CodexRuntimeInbound>.Continuation] = [:]
    private var orphans: [String: [RuntimeRPCMessage]] = [:]
    private var orphanOrder: [String] = []

    init(socketPath: String? = nil) {
        self.socketPath = socketPath ?? Self.defaultSocketPath()
    }

    var version: String? { connection?.version }

    var address: CodexRuntimeAddress? { connection?.address }

    func prepare() async throws {
        _ = try await connect()
    }

    func request(_ method: String, _ params: RuntimeJSON = .object([:])) async throws -> RuntimeJSON {
        try await connect().rpc.request(method, params)
    }

    func requestIfConnected(_ method: String, _ params: RuntimeJSON = .object([:])) async throws -> RuntimeJSON? {
        guard let connection else { return nil }
        return try await connection.rpc.request(method, params)
    }

    func respond(to id: RuntimeJSON, result: RuntimeJSON) async throws {
        guard let connection else { throw AgentRuntimeError.exited(nil) }
        try await connection.rpc.respond(to: id, result: result)
    }

    func subscribe(_ threadID: String) -> AsyncStream<CodexRuntimeInbound> {
        let (stream, continuation) = AsyncStream<CodexRuntimeInbound>.makeStream(bufferingPolicy: .unbounded)
        routes[threadID]?.finish()
        routes[threadID] = continuation
        orphans.removeValue(forKey: threadID)?.forEach { continuation.yield(.message($0)) }
        orphanOrder.removeAll { $0 == threadID }
        if connection == nil, connecting == nil { continuation.yield(.closed(nil)) }
        return stream
    }

    func unsubscribe(_ threadID: String) {
        routes.removeValue(forKey: threadID)?.finish()
    }

    func shutdown() async {
        generation += 1
        connecting?.cancel()
        connecting = nil
        guard let current = connection else { return }
        connection = nil
        current.socket.close()
        await current.process.stop()
        try? FileManager.default.removeItem(atPath: current.address.socketPath)
        closeRoutes(nil)
    }

    private func connect() async throws -> Connection {
        if let connection { return connection }
        let task = connecting ?? launchTask()
        do {
            let established = try await task.value
            guard established.generation == generation else {
                established.socket.close()
                await established.process.stop()
                throw AgentRuntimeError.exited(nil)
            }
            if connecting == task {
                connecting = nil
                connection = established
                listen(to: established)
            }
            return established
        } catch {
            if connecting == task { connecting = nil }
            throw error
        }
    }

    private func launchTask() -> Task<Connection, Error> {
        generation += 1
        let task = Task { [socketPath, generation] in try await Self.launch(socketPath: socketPath, generation: generation) }
        connecting = task
        return task
    }

    private func listen(to connection: Connection) {
        let rpc = connection.rpc, socket = connection.socket, output = connection.process.output, generation = connection.generation
        Task { [weak self] in
            for await message in rpc.incoming { await self?.route(message) }
            await self?.lost(generation)
        }
        Task {
            for await _ in output {}
            socket.close()
        }
    }

    private func route(_ message: RuntimeRPCMessage) async {
        guard let threadID = Self.threadID(of: message) else {
            if case .request(let id, _, _) = message { await reject(id) }
            return
        }
        if let route = routes[threadID] {
            route.yield(.message(message))
            return
        }
        if case .request(let id, _, _) = message {
            await reject(id)
            return
        }
        keepOrphan(message, for: threadID)
    }

    private func reject(_ id: RuntimeJSON) async {
        try? await connection?.rpc.respond(to: id, error: RuntimeRPCError(code: -32601, message: "Heka does not handle this request."))
    }

    private func keepOrphan(_ message: RuntimeRPCMessage, for threadID: String) {
        if orphans[threadID] == nil {
            orphanOrder.append(threadID)
            if orphanOrder.count > Self.orphanThreads { orphans[orphanOrder.removeFirst()] = nil }
        }
        orphans[threadID, default: []].append(message)
        if orphans[threadID, default: []].count > Self.orphanLimit { orphans[threadID]?.removeFirst() }
    }

    private func lost(_ generation: Int) async {
        guard let current = connection, current.generation == generation else { return }
        connection = nil
        let diagnostic = current.process.termination?.diagnostic
        current.socket.close()
        await current.process.stop()
        try? FileManager.default.removeItem(atPath: current.address.socketPath)
        closeRoutes(diagnostic.flatMap { $0.isEmpty ? nil : $0 })
    }

    private func closeRoutes(_ error: String?) {
        let closing = routes
        routes = [:]
        orphans = [:]
        orphanOrder = []
        closing.values.forEach { route in
            route.yield(.closed(error))
            route.finish()
        }
    }

    static func threadID(of message: RuntimeRPCMessage) -> String? {
        let params: RuntimeJSON = switch message {
        case .notification(_, let params), .request(_, _, let params): params
        }
        return params["threadId"]?.string ?? params["thread"]?["id"]?.string
    }

    static func defaultSocketPath() -> String {
        let name = "codex.sock"
        for parent in [NSTemporaryDirectory(), "/tmp"] {
            let template = (parent as NSString).appendingPathComponent("heka-codex.XXXXXX")
            guard template.utf8.count + name.utf8.count + 1 <= maximumSocketPath else { continue }
            var buffer = Array(template.utf8CString)
            guard let created = mkdtemp(&buffer) else { continue }
            return (String(cString: created) as NSString).appendingPathComponent(name)
        }
        return (NSTemporaryDirectory() as NSString).appendingPathComponent("heka-codex-\(UUID().uuidString.prefix(8)).sock")
    }

    private static func launch(socketPath: String, generation: Int) async throws -> Connection {
        let executable = try await RuntimeExecutable.resolve("codex")
        try? FileManager.default.removeItem(atPath: socketPath)
        let shell = RuntimeExecutable(path: "/bin/sh", searchPath: executable.searchPath)
        let process = try RuntimeProcess(executable: shell, arguments: ["-c", watchdog, executable.path, "unix://\(socketPath)"],
                                         directory: FileManager.default.homeDirectoryForCurrentUser.path)
        do {
            try await waitForSocket(socketPath, process: process)
            let socket = CodexRuntimeSocket(path: socketPath)
            try await socket.open()
            let rpc = RuntimeRPC(framing: .lines, versionField: false) { try socket.send(Data($0.dropLast())) }
            Task {
                for await frame in socket.messages { await rpc.receive(frame) }
                await rpc.close(AgentRuntimeError.exited(process.termination?.diagnostic))
            }
            let version = try await initialize(rpc)
            return Connection(rpc: rpc, process: process, socket: socket,
                              address: CodexRuntimeAddress(executable: executable, socketPath: socketPath),
                              generation: generation, version: version)
        } catch {
            await process.stop()
            try? FileManager.default.removeItem(atPath: socketPath)
            throw error
        }
    }

    private static func waitForSocket(_ path: String, process: RuntimeProcess) async throws {
        let deadline = ContinuousClock.now + .seconds(20)
        while !FileManager.default.fileExists(atPath: path) {
            if let termination = process.termination {
                throw AgentRuntimeError.exited(termination.diagnostic.isEmpty ? nil : termination.diagnostic)
            }
            guard ContinuousClock.now < deadline else {
                throw AgentRuntimeError.protocolError(String(localized: "Codex did not answer in time."))
            }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    private static func initialize(_ rpc: RuntimeRPC) async throws -> String? {
        let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let result = try await rpc.request("initialize", [
            "clientInfo": ["name": "heka", "title": "Heka", "version": .string(appVersion)],
            "capabilities": ["experimentalApi": false],
        ])
        try await rpc.notify("initialized")
        return result["userAgent"]?.string.flatMap(agentVersion)
    }

    static func agentVersion(_ userAgent: String) -> String? {
        guard let slash = userAgent.firstIndex(of: "/") else { return nil }
        let rest = userAgent[userAgent.index(after: slash)...]
        return rest.split(separator: " ").first.map(String.init)
    }
}
