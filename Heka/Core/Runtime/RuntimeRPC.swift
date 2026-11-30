import Foundation

enum RuntimeRPCMessage: Equatable, Sendable {
    case notification(method: String, params: RuntimeJSON)
    case request(id: RuntimeJSON, method: String, params: RuntimeJSON)
}

struct RuntimeRPCError: LocalizedError, Equatable, Sendable {
    let code: Int
    let message: String
    var data: RuntimeJSON?

    var errorDescription: String? { message }
}

actor RuntimeRPC {
    private let send: @Sendable (Data) throws -> Void
    private let framing: RuntimeFraming
    private let versionField: Bool
    private var nextID = 1
    private var pending: [Int: CheckedContinuation<RuntimeJSON, Error>] = [:]
    private var closedError: Error?
    private let continuation: AsyncStream<RuntimeRPCMessage>.Continuation
    let incoming: AsyncStream<RuntimeRPCMessage>

    init(framing: RuntimeFraming, versionField: Bool, send: @escaping @Sendable (Data) throws -> Void) {
        self.framing = framing
        self.versionField = versionField
        self.send = send
        (incoming, continuation) = AsyncStream<RuntimeRPCMessage>.makeStream(bufferingPolicy: .unbounded)
    }

    init(process: RuntimeProcess, framing: RuntimeFraming, versionField: Bool) {
        self.init(framing: framing, versionField: versionField) { try process.write($0) }
        let output = process.output
        Task { [weak self] in
            var decoder = RuntimeFrameDecoder(framing: framing)
            do {
                for await chunk in output {
                    for frame in try decoder.append(chunk) { await self?.receive(frame) }
                }
                await self?.close(AgentRuntimeError.exited(process.termination?.diagnostic))
            } catch {
                await self?.close(AgentRuntimeError.protocolError(String(localized: "The agent sent an unreadable message.")))
            }
        }
    }

    static let defaultTimeout: Duration = .seconds(120)

    func request(_ method: String, _ params: RuntimeJSON = .object([:]), timeout: Duration? = RuntimeRPC.defaultTimeout) async throws -> RuntimeJSON {
        if let closedError { throw closedError }
        let id = nextID
        nextID += 1
        let message = envelope(["id": .number(Double(id)), "method": .string(method), "params": params])
        let watchdog = timeout.map { timeout in
            Task { [weak self] in
                try await Task.sleep(for: timeout)
                await self?.expire(id, method: method)
            }
        }
        defer { watchdog?.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            do { try write(message) } catch {
                pending[id] = nil
                continuation.resume(throwing: error)
            }
        }
    }

    func notify(_ method: String, _ params: RuntimeJSON? = nil) throws {
        var fields: [String: RuntimeJSON] = ["method": .string(method)]
        if let params { fields["params"] = params }
        try write(envelope(fields))
    }

    func respond(to id: RuntimeJSON, result: RuntimeJSON) throws {
        try write(envelope(["id": id, "result": result]))
    }

    func respond(to id: RuntimeJSON, error: RuntimeRPCError) throws {
        var fields: [String: RuntimeJSON] = ["code": .number(Double(error.code)), "message": .string(error.message)]
        if let data = error.data { fields["data"] = data }
        try write(envelope(["id": id, "error": .object(fields)]))
    }

    func receive(_ frame: Data) {
        guard let message = try? RuntimeJSON(data: frame), case .object(let fields) = message else { return }
        let method = fields["method"]?.string
        let id = fields["id"]
        switch (method, id) {
        case let (method?, id?) where id != .null:
            continuation.yield(.request(id: id, method: method, params: fields["params"] ?? .null))
        case let (method?, _):
            continuation.yield(.notification(method: method, params: fields["params"] ?? .null))
        case let (nil, id?):
            resolve(id: id, fields: fields)
        default:
            break
        }
    }

    func close(_ error: Error) {
        guard closedError == nil else { return }
        closedError = error
        let waiting = pending
        pending = [:]
        waiting.values.forEach { $0.resume(throwing: error) }
        continuation.finish()
    }

    private func expire(_ id: Int, method: String) {
        pending.removeValue(forKey: id)?.resume(throwing: AgentRuntimeError.protocolError(String(localized: "The agent did not answer \(method) in time.")))
    }

    private func resolve(id: RuntimeJSON, fields: [String: RuntimeJSON]) {
        guard let key = id.int ?? id.string.flatMap(Int.init), let waiter = pending.removeValue(forKey: key) else { return }
        if let error = fields["error"], !error.isNull {
            waiter.resume(throwing: RuntimeRPCError(code: error["code"]?.int ?? -1,
                                                    message: error["message"]?.string ?? error.compactText,
                                                    data: error["data"]))
        } else {
            waiter.resume(returning: fields["result"] ?? .null)
        }
    }

    private func envelope(_ fields: [String: RuntimeJSON]) -> RuntimeJSON {
        var fields = fields
        if versionField { fields["jsonrpc"] = "2.0" }
        return .object(fields)
    }

    private func write(_ message: RuntimeJSON) throws {
        try send(framing.encode(try message.data()))
    }
}
