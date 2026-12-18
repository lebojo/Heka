import Foundation

actor OpenCodeRuntimeServer {
    enum Signal: Equatable, Sendable {
        case connected
        case event(RuntimeJSON)
        case lost(String)
    }

    struct Endpoint: Equatable, Sendable {
        let url: URL
        let password: String
        let version: String
        let isShared: Bool
    }

    struct Attachment: Equatable, Sendable {
        let executable: String
        let endpoint: Endpoint
    }

    static let shared = OpenCodeRuntimeServer()
    static let minimumMajorVersion = 2
    static let user = "opencode"
    static let launcher = """
        exec 3<&0
        "$0" serve --hostname 127.0.0.1 --port 0 </dev/null &
        server=$!
        (read -r _ <&3; kill -INT "$server" 2>/dev/null) &
        watcher=$!
        trap 'kill -INT "$server" 2>/dev/null' INT TERM HUP
        wait "$server"
        status=$?
        kill "$watcher" 2>/dev/null
        exit "$status"
        """

    private let executableName: String
    private let serviceFile: URL?
    private let idleShutdown: Duration
    private let session: URLSession
    private var executable: RuntimeExecutable?
    private var endpoint: Endpoint?
    private var connecting: Task<Endpoint, Error>?
    private var process: RuntimeProcess?
    private var subscribers: [UUID: AsyncStream<Signal>.Continuation] = [:]
    private var stream: Task<Void, Never>?
    private var shutdown: Task<Void, Never>?
    private var isStreaming = false

    init(executableName: String = "opencode", serviceFile: URL? = OpenCodeRuntimeServer.defaultServiceFile,
         idleShutdown: Duration = .seconds(30)) {
        self.executableName = executableName
        self.serviceFile = serviceFile
        self.idleShutdown = idleShutdown
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = .infinity
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration)
    }

    static var defaultServiceFile: URL {
        let environment = ProcessInfo.processInfo.environment
        let state = environment["XDG_STATE_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/state")
        return state.appendingPathComponent("opencode/service.json")
    }

    var ownsProcess: Bool { process != nil }

    func connect() async throws -> Endpoint {
        if let endpoint, process?.isRunning ?? true { return endpoint }
        if let connecting { return try await connecting.value }
        let task = Task { try await discover() }
        connecting = task
        defer { connecting = nil }
        let found = try await task.value
        endpoint = found
        return found
    }

    func attachment() async -> Attachment? {
        guard let endpoint = try? await connect(), let executable = try? await resolvedExecutable() else { return nil }
        return Attachment(executable: executable.path, endpoint: endpoint)
    }

    func subscribe() async throws -> (UUID, AsyncStream<Signal>) {
        _ = try await connect()
        shutdown?.cancel()
        shutdown = nil
        let id = UUID()
        let (signals, continuation) = AsyncStream<Signal>.makeStream(bufferingPolicy: .unbounded)
        subscribers[id] = continuation
        if isStreaming { continuation.yield(.connected) }
        if stream == nil { stream = Task { await run() } }
        let deadline = ContinuousClock.now + .seconds(15)
        while !isStreaming, stream != nil, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(50)) }
        guard isStreaming else {
            unsubscribe(id)
            throw AgentRuntimeError.protocolError(String(localized: "Heka could not follow the OpenCode server events."))
        }
        return (id, signals)
    }

    func unsubscribe(_ id: UUID) {
        subscribers.removeValue(forKey: id)?.finish()
        guard subscribers.isEmpty else { return }
        stream?.cancel()
        stream = nil
        isStreaming = false
        scheduleShutdown()
    }

    func releaseWhenIdle() {
        guard subscribers.isEmpty else { return }
        scheduleShutdown()
    }

    func request(_ method: String, _ path: String, query: [URLQueryItem] = [], body: RuntimeJSON? = nil) async throws -> RuntimeJSON {
        do {
            return try await send(method, path, query: query, body: body, to: try await connect())
        } catch let error as URLError where Self.isUnreachable(error) {
            invalidate()
            return try await send(method, path, query: query, body: body, to: try await connect())
        }
    }

    func requestIfRunning(_ method: String, _ path: String, query: [URLQueryItem] = []) async throws -> RuntimeJSON? {
        guard let endpoint = await runningEndpoint() else { return nil }
        return try await send(method, path, query: query, body: nil, to: endpoint)
    }

    private func runningEndpoint() async -> Endpoint? {
        if let endpoint, process?.isRunning == true { return endpoint }
        if let connecting { return try? await connecting.value }
        return await sharedService()
    }

    func stop() async {
        for continuation in subscribers.values { continuation.finish() }
        subscribers = [:]
        stream?.cancel()
        stream = nil
        isStreaming = false
        shutdown?.cancel()
        shutdown = nil
        await stopIdleProcess()
    }

    private func scheduleShutdown() {
        guard process != nil else { return }
        let delay = idleShutdown
        shutdown?.cancel()
        shutdown = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await stopIdleProcess()
        }
    }

    private func stopIdleProcess() async {
        guard subscribers.isEmpty, let process else { return }
        self.process = nil
        endpoint = nil
        await process.stop()
    }

    private func invalidate() {
        endpoint = nil
        if let process, !process.isRunning { self.process = nil }
    }

    private func run() async {
        var failures = 0
        while !Task.isCancelled, !subscribers.isEmpty {
            do {
                let endpoint = try await connect()
                var request = Self.request("GET", path: "/api/event", query: [], endpoint: endpoint)
                request.timeoutInterval = 120
                request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                let (bytes, response) = try await session.bytes(for: request)
                try Self.validate(response, expecting: "text/event-stream", version: endpoint.version)
                failures = 0
                isStreaming = true
                broadcast(.connected)
                for try await line in bytes.lines {
                    if let event = Self.event(fromLine: line) { broadcast(.event(event)) }
                }
            } catch is CancellationError {
                break
            } catch let error as AgentRuntimeError {
                if case .unsupportedVersion = error { broadcastLost(error.localizedDescription); break }
                failures += 1
                if failures >= 6 { broadcastLost(error.localizedDescription); break }
            } catch {
                guard !Task.isCancelled else { break }
                failures += 1
                if failures >= 3 { invalidate() }
                if failures >= 6 { broadcastLost(error.localizedDescription); break }
            }
            isStreaming = false
            try? await Task.sleep(for: .milliseconds(min(4_000, 250 << min(failures, 4))))
        }
        isStreaming = false
    }

    private func broadcast(_ signal: Signal) {
        for continuation in subscribers.values { continuation.yield(signal) }
    }

    private func broadcastLost(_ message: String) {
        broadcast(.lost(message))
        for continuation in subscribers.values { continuation.finish() }
        subscribers = [:]
        stream = nil
    }

    private func send(_ method: String, _ path: String, query: [URLQueryItem], body: RuntimeJSON?, to endpoint: Endpoint) async throws -> RuntimeJSON {
        var request = Self.request(method, path: path, query: query, endpoint: endpoint)
        if let body {
            request.httpBody = try body.data()
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AgentRuntimeError.protocolError(String(localized: "OpenCode sent an invalid response.")) }
        if http.statusCode >= 400 {
            let message = (try? RuntimeJSON(data: data))?["message"]?.string ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            throw OpenCodeRuntimeServerError(status: http.statusCode, message: message)
        }
        guard !data.isEmpty else { return .null }
        try Self.validate(response, expecting: "json", version: endpoint.version)
        return try RuntimeJSON(data: data)
    }

    private func discover() async throws -> Endpoint {
        if let shared = await sharedService() { return shared }
        return try await launch()
    }

    private func sharedService() async -> Endpoint? {
        guard let serviceFile, let data = try? Data(contentsOf: serviceFile), let service = try? RuntimeJSON(data: data),
              let address = service["url"]?.string, let url = URL(string: address) else { return nil }
        if let pid = service["pid"]?.int, kill(pid_t(pid), 0) != 0, errno != EPERM { return nil }
        let password = service["password"]?.string ?? ""
        guard let version = try? await info(url: url, password: password),
              Self.isSupported(version) else { return nil }
        return Endpoint(url: url, password: password, version: version, isShared: true)
    }

    private func launch() async throws -> Endpoint {
        let executable = try await resolvedExecutable()
        let password = UUID().uuidString
        let shell = RuntimeExecutable(path: "/bin/sh", searchPath: executable.searchPath)
        let process = try RuntimeProcess(executable: shell, arguments: ["-c", Self.launcher, executable.path],
                                         directory: FileManager.default.homeDirectoryForCurrentUser.path,
                                         environment: ["OPENCODE_PASSWORD": password])
        do {
            let url = try await Self.listeningAddress(in: process.output, timeout: .seconds(30))
            let version = try await info(url: url, password: password)
            guard Self.isSupported(version) else { throw AgentRuntimeError.unsupportedVersion(Self.versionMessage(version)) }
            self.process = process
            return Endpoint(url: url, password: password, version: version, isShared: false)
        } catch {
            let diagnostic = process.termination?.diagnostic
            await process.stop()
            if let diagnostic, !diagnostic.isEmpty, !(error is AgentRuntimeError) { throw AgentRuntimeError.exited(diagnostic) }
            throw error
        }
    }

    private func resolvedExecutable() async throws -> RuntimeExecutable {
        if let executable { return executable }
        let resolved = try await RuntimeExecutable.resolve(executableName)
        executable = resolved
        return resolved
    }

    private func info(url: URL, password: String) async throws -> String {
        let endpoint = Endpoint(url: url, password: password, version: "", isShared: false)
        var request = Self.request("GET", path: "/api/info", query: [], endpoint: endpoint)
        request.timeoutInterval = 5
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode == 401 {
            throw AgentRuntimeError.protocolError(String(localized: "The OpenCode server refused Heka’s password."))
        }
        try Self.validate(response, expecting: "json", version: nil)
        guard let version = try RuntimeJSON(data: data)["version"]?.string else {
            throw AgentRuntimeError.unsupportedVersion(Self.versionMessage(nil))
        }
        return version
    }

    static func request(_ method: String, path: String, query: [URLQueryItem], endpoint: Endpoint) -> URLRequest {
        var components = URLComponents(url: endpoint.url, resolvingAgainstBaseURL: false) ?? URLComponents()
        components.path = path
        components.queryItems = query.isEmpty ? nil : query
        var request = URLRequest(url: components.url ?? endpoint.url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let credentials = Data("\(user):\(endpoint.password)".utf8).base64EncodedString()
        request.setValue("Basic \(credentials)", forHTTPHeaderField: "Authorization")
        return request
    }

    static func validate(_ response: URLResponse, expecting type: String, version: String?) throws {
        guard let http = response as? HTTPURLResponse else { throw AgentRuntimeError.protocolError(String(localized: "OpenCode sent an invalid response.")) }
        let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        guard http.statusCode < 400 else {
            throw OpenCodeRuntimeServerError(status: http.statusCode, message: HTTPURLResponse.localizedString(forStatusCode: http.statusCode))
        }
        guard contentType.contains(type) else { throw AgentRuntimeError.unsupportedVersion(versionMessage(version)) }
    }

    static func event(fromLine line: String) -> RuntimeJSON? {
        guard line.hasPrefix("data:") else { return nil }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        return try? RuntimeJSON(data: Data(payload.utf8))
    }

    static func listeningAddress(in output: AsyncStream<Data>, timeout: Duration) async throws -> URL {
        try await withThrowingTaskGroup(of: URL?.self) { group in
            group.addTask {
                var buffer = ""
                for await chunk in output {
                    buffer += String(decoding: chunk, as: UTF8.self)
                    if let url = address(in: buffer) { return url }
                }
                return nil
            }
            group.addTask {
                try await Task.sleep(for: timeout)
                return nil
            }
            let found = try await group.next() ?? nil
            group.cancelAll()
            guard let found else { throw AgentRuntimeError.exited(String(localized: "The OpenCode server did not start.")) }
            return found
        }
    }

    static func address(in output: String) -> URL? {
        guard let range = output.range(of: #"listening on (https?://[^\s]+)"#, options: .regularExpression) else { return nil }
        let match = output[range].replacingOccurrences(of: "listening on ", with: "")
        return URL(string: match)
    }

    static func isSupported(_ version: String) -> Bool {
        let major = version.split(separator: ".").first.flatMap { Int($0.filter(\.isNumber)) } ?? 0
        return major >= minimumMajorVersion
    }

    static func versionMessage(_ version: String?) -> String {
        let found = version.map { "OpenCode \($0)" } ?? String(localized: "This OpenCode server")
        return String(localized: "\(found) does not offer the /api server Heka needs. Update OpenCode to version \(minimumMajorVersion) or later with “opencode upgrade”.")
    }

    private static func isUnreachable(_ error: URLError) -> Bool {
        [.cannotConnectToHost, .networkConnectionLost, .cannotFindHost, .notConnectedToInternet, .timedOut].contains(error.code)
    }
}

struct OpenCodeRuntimeServerError: LocalizedError, Equatable, Sendable {
    let status: Int
    let message: String

    var errorDescription: String? { message }
}
