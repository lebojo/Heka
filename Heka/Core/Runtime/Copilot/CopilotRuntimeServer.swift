import Foundation

actor CopilotRuntimeServer {
    enum Delivery: Equatable, Sendable {
        case event(RuntimeJSON)
        case userInput(requestID: RuntimeJSON, params: RuntimeJSON)
        case closed(String?)
    }

    struct Handshake: Equatable, Sendable {
        let version: String?
        let protocolVersion: Int?
    }

    private struct Connection: Sendable {
        let generation: Int
        let process: RuntimeProcess
        let rpc: RuntimeRPC
    }

    private struct Subscriber: Sendable {
        let generation: Int
        let continuation: AsyncStream<Delivery>.Continuation
    }

    static let shared = CopilotRuntimeServer()
    static let protocolVersion = 4
    static let arguments = ["--headless", "--no-auto-update", "--stdio"]
    private static let backlogLimit = 4_000
    private static let backlogSessions = 32

    nonisolated let launcher: any RuntimeLauncher
    private let executableName: String
    private var connection: Connection?
    private var launching: Task<Connection, Error>?
    private var generation = 0
    private var epoch = 0
    private var subscribers: [String: Subscriber] = [:]
    private var backlog: [String: [Delivery]] = [:]
    private var backlogOrder: [String] = []
    private(set) var handshake: Handshake?

    init(executableName: String = "copilot", launcher: any RuntimeLauncher = HostRuntimeLauncher()) {
        self.executableName = executableName
        self.launcher = launcher
    }

    func ensureAvailable(_ sessionID: String) async throws {
        let directory = launcher.configDirectory("COPILOT_HOME", default: ".copilot", executable: nil)
            .appending(path: "session-state", directoryHint: .isDirectory)
        let locked = CopilotRuntimeSessionLock.lockedProcesses(of: sessionID, in: directory)
        guard !locked.isEmpty else { return }
        let others = await launcher.livingProcesses(locked, excluding: connection?.process)
        try CopilotRuntimeSessionLock.refuse(heldBy: others.first)
    }

    func connect() async throws {
        _ = try await current()
    }

    func request(_ method: String, _ params: RuntimeJSON = .object([:])) async throws -> RuntimeJSON {
        try await current().rpc.request(method, params)
    }

    func respond(to id: RuntimeJSON, result: RuntimeJSON) async throws {
        guard let connection else { throw AgentRuntimeError.exited(nil) }
        try await connection.rpc.respond(to: id, result: result)
    }

    func respond(to id: RuntimeJSON, error: RuntimeRPCError) async throws {
        guard let connection else { throw AgentRuntimeError.exited(nil) }
        try await connection.rpc.respond(to: id, error: error)
    }

    func subscribe(_ sessionID: String) -> AsyncStream<Delivery> {
        let (stream, continuation) = AsyncStream<Delivery>.makeStream(bufferingPolicy: .unbounded)
        subscribers.removeValue(forKey: sessionID)?.continuation.finish()
        for delivery in backlog.removeValue(forKey: sessionID) ?? [] { continuation.yield(delivery) }
        backlogOrder.removeAll { $0 == sessionID }
        guard let connection, connection.process.isRunning else {
            continuation.yield(.closed(nil))
            continuation.finish()
            return stream
        }
        subscribers[sessionID] = Subscriber(generation: connection.generation, continuation: continuation)
        return stream
    }

    func unsubscribe(_ sessionID: String) {
        subscribers.removeValue(forKey: sessionID)?.continuation.finish()
        backlog[sessionID] = nil
        backlogOrder.removeAll { $0 == sessionID }
    }

    func shutdown() async {
        epoch += 1
        launching?.cancel()
        launching = nil
        guard let connection else { return }
        self.connection = nil
        close(generation: connection.generation, error: nil)
        await launcher.stop(connection.process)
    }

    private func current() async throws -> Connection {
        if let connection, connection.process.isRunning { return connection }
        let started = epoch
        let task = launching ?? Task { try await launch() }
        launching = task
        do {
            let launched = try await task.value
            if launching == task { launching = nil }
            guard started == epoch else {
                close(generation: launched.generation, error: nil)
                await launcher.stop(launched.process)
                throw AgentRuntimeError.exited(nil)
            }
            if connection?.generation ?? 0 < launched.generation { connection = launched }
            return launched
        } catch {
            if launching == task { launching = nil }
            throw error
        }
    }

    private func launch() async throws -> Connection {
        let executable = try await launcher.resolve(executableName)
        let process = try await launcher.process(executable, arguments: Self.arguments, directory: launcher.homeDirectory.path, environment: [:])
        let rpc = RuntimeRPC(process: process, framing: .contentLength, versionField: true)
        generation += 1
        let connection = Connection(generation: generation, process: process, rpc: rpc)
        listen(to: connection)
        do {
            try await greet(connection)
            return connection
        } catch {
            await launcher.stop(process)
            throw error
        }
    }

    private func greet(_ connection: Connection) async throws {
        let reply = try await connection.rpc.request("connect")
        let handshake = Handshake(version: reply["version"]?.string, protocolVersion: reply["protocolVersion"]?.int)
        self.handshake = handshake
        guard handshake.protocolVersion == Self.protocolVersion else {
            let version = handshake.version ?? "?"
            let speaks = handshake.protocolVersion.map(String.init) ?? "?"
            throw AgentRuntimeError.unsupportedVersion(
                String(localized: "GitHub Copilot CLI \(version) uses protocol \(speaks), Heka needs protocol \(Self.protocolVersion). Update Copilot with `copilot update`."))
        }
        let status = try? await connection.rpc.request("auth.getStatus")
        if status?["isAuthenticated"]?.bool == false {
            throw AgentRuntimeError.protocolError(
                String(localized: "GitHub Copilot is not signed in. Run `copilot login` in a terminal, then try again."))
        }
    }

    private func listen(to connection: Connection) {
        let incoming = connection.rpc.incoming
        let generation = connection.generation
        let process = connection.process
        Task { [weak self] in
            for await message in incoming { await self?.route(message, rpc: connection.rpc) }
            await self?.close(generation: generation, error: Self.diagnostic(of: process))
        }
    }

    private static func diagnostic(of process: RuntimeProcess) -> String? {
        guard let termination = process.termination else { return nil }
        let lastLine = termination.diagnostic.split(whereSeparator: \.isNewline).last.map(String.init)
        return lastLine ?? String(localized: "GitHub Copilot stopped (status \(String(termination.status))).")
    }

    private func route(_ message: RuntimeRPCMessage, rpc: RuntimeRPC) async {
        switch message {
        case .notification("session.event", let params):
            guard let sessionID = params["sessionId"]?.string, let event = params["event"] else { return }
            deliver(.event(event), to: sessionID)
        case .request(let id, "userInput.request", let params):
            guard let sessionID = params["sessionId"]?.string else {
                try? await rpc.respond(to: id, error: RuntimeRPCError(code: -32602, message: "Missing sessionId"))
                return
            }
            deliver(.userInput(requestID: id, params: params), to: sessionID)
        case .request(let id, let method, _):
            try? await rpc.respond(to: id, error: RuntimeRPCError(code: -32601, message: "Heka does not handle \(method)"))
        case .notification:
            return
        }
    }

    private func deliver(_ delivery: Delivery, to sessionID: String) {
        if let subscriber = subscribers[sessionID] {
            subscriber.continuation.yield(delivery)
            return
        }
        if backlog[sessionID] == nil {
            backlogOrder.append(sessionID)
            if backlogOrder.count > Self.backlogSessions { backlog[backlogOrder.removeFirst()] = nil }
        }
        backlog[sessionID, default: []].append(delivery)
        if backlog[sessionID, default: []].count > Self.backlogLimit { backlog[sessionID]?.removeFirst() }
    }

    private func close(generation closed: Int, error: String?) {
        if connection?.generation == closed { connection = nil }
        let waiting = subscribers.filter { $0.value.generation <= closed }
        waiting.keys.forEach { subscribers[$0] = nil }
        if closed == generation {
            backlog = [:]
            backlogOrder = []
        }
        for subscriber in waiting.values {
            subscriber.continuation.yield(.closed(error))
            subscriber.continuation.finish()
        }
    }
}
