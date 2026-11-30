import Foundation
import Network
import Observation

@MainActor @Observable final class RelayClient {
    enum State: Equatable {
        case off, connecting, online, failed(String)
    }

    private(set) var state = State.off
    @ObservationIgnored private var route: RelayRoute?
    @ObservationIgnored private var task: Task<Void, Never>?

    var status: String {
        switch state {
        case .off: String(localized: "Access from anywhere off")
        case .connecting: String(localized: "Connecting to the relay…")
        case .online: String(localized: "Reachable from anywhere through the relay")
        case .failed(let message): message
        }
    }

    func run(_ route: RelayRoute?) {
        guard route != self.route || (route != nil && task == nil) else { return }
        stop()
        guard let route else { return }
        self.route = route
        state = .connecting
        task = Task { [weak self] in await self?.keepConnected(route) }
    }

    func stop() {
        task?.cancel()
        task = nil
        route = nil
        state = .off
    }

    private func keepConnected(_ route: RelayRoute) async {
        var delay = Duration.seconds(1)
        while !Task.isCancelled {
            do {
                try await RelayTunnel.serve(route, localPort: RemoteProtocol.port) { [weak self] in
                    guard let self, self.route == route, !Task.isCancelled else { return }
                    state = .online
                }
                delay = .seconds(1)
            } catch {
                guard !Task.isCancelled else { return }
                if case .online = state { delay = .seconds(1) }
                let message = error is NWError ? String(localized: "The relay \(route.server.address) isn’t responding.") : error.localizedDescription
                state = .failed(String(localized: "\(message) Retrying…"))
            }
            do { try await Task.sleep(for: delay) } catch { return }
            delay = min(delay * 2, .seconds(30))
            if !Task.isCancelled, state != .online { state = .connecting }
        }
    }
}

enum RelayTunnel {
    private static let queue = DispatchQueue(label: "ch.jordanchap.heka.relay")
    private static let replyTimeout = Duration.seconds(15)
    private static let silenceTimeout = Duration.seconds(70)

    static func serve(_ route: RelayRoute, localPort: UInt16, online: @escaping @MainActor @Sendable () -> Void) async throws {
        let control = connection(to: route.server.host, port: route.server.port)
        let lines = RelayLineReader(connection: control)
        try await withTaskCancellationHandler {
            defer { control.cancel() }
            control.start(queue: queue)
            let reply = try await RemoteChannel.withTimeout(replyTimeout, on: control, failure: unreachable(route)) {
                try await send(RelayPreamble.line(.hello, id: route.hostID, password: route.password), on: control)
                return try await lines.next(failure: refused)
            }
            guard reply == "OK" else { throw refused }
            await online()
            try await withThrowingDiscardingTaskGroup { group in
                while true {
                    let line = try await RemoteChannel.withTimeout(silenceTimeout, on: control, failure: lost) {
                        try await lines.next(failure: lost)
                    }
                    if line == "PING" {
                        try await RemoteChannel.withTimeout(replyTimeout, on: control, failure: lost) {
                            try await send(Data("PONG\n".utf8), on: control)
                        }
                    } else if line.hasPrefix("OPEN "), case let session = String(line.dropFirst(5)), !session.isEmpty {
                        group.addTask { await bridge(session: session, route: route, localPort: localPort) }
                    }
                }
            }
        } onCancel: { control.cancel() }
    }

    private static func bridge(session: String, route: RelayRoute, localPort: UInt16) async {
        let relay = connection(to: route.server.host, port: route.server.port)
        let local = connection(to: "127.0.0.1", port: localPort)
        let close: @Sendable () -> Void = { relay.cancel(); local.cancel() }
        await withTaskCancellationHandler {
            relay.start(queue: queue)
            local.start(queue: queue)
            let join = RelayPreamble.line(.join, id: session, password: route.password)
            guard (try? await RemoteChannel.withTimeout(replyTimeout, on: relay, failure: CancellationError(), {
                try await send(join, on: relay)
            })) != nil else {
                close()
                return
            }
            await withTaskGroup { group in
                group.addTask { await pump(from: relay, to: local) }
                group.addTask { await pump(from: local, to: relay) }
                await group.next()
                close()
            }
        } onCancel: { close() }
    }

    private static func pump(from source: NWConnection, to destination: NWConnection) async {
        while let data = try? await receive(on: source) {
            guard (try? await send(data, on: destination)) != nil else { return }
        }
    }

    private static func connection(to host: String, port: UInt16) -> NWConnection {
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 10
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 15
        tcp.keepaliveInterval = 5
        tcp.keepaliveCount = 3
        tcp.noDelay = true
        return NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: NWParameters(tls: nil, tcp: tcp))
    }

    static func send(_ data: Data, on connection: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            })
        }
    }

    static func receive(on connection: NWConnection) async throws -> Data? {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data?, Error>) in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, complete, error in
                if let data, !data.isEmpty { continuation.resume(returning: data) }
                else if let error { continuation.resume(throwing: error) }
                else if complete { continuation.resume(returning: nil) }
                else { continuation.resume(throwing: CancellationError()) }
            }
        }
    }

    private static func unreachable(_ route: RelayRoute) -> RemoteError {
        RemoteError(message: String(localized: "The relay \(route.server.address) isn’t responding."))
    }

    private static var refused: RemoteError {
        RemoteError(message: String(localized: "The relay refused the connection. Check its password and that the Mac’s clock is set automatically."))
    }

    private static var lost: RemoteError {
        RemoteError(message: String(localized: "Lost the connection to the relay."))
    }
}

private actor RelayLineReader {
    private static let maximumLine = 512
    private let connection: NWConnection
    private var buffer = Data()

    init(connection: NWConnection) {
        self.connection = connection
    }

    func next(failure: RemoteError) async throws -> String {
        while true {
            if let end = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                let line = String(decoding: buffer[buffer.startIndex..<end], as: UTF8.self)
                buffer.removeSubrange(buffer.startIndex...end)
                return line
            }
            guard buffer.count < Self.maximumLine, let data = try await RelayTunnel.receive(on: connection) else { throw failure }
            buffer.append(data)
        }
    }
}
