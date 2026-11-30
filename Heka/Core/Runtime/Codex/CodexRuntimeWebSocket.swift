import Foundation
import Network
import os

struct CodexRuntimeWebSocketCodec: Sendable {
    enum Frame: Equatable, Sendable {
        case text(Data)
        case ping(Data)
        case close
    }

    enum CodecError: Error, Equatable {
        case handshakeRejected(String)
        case oversized
    }

    private static let headerEnd = Data("\r\n\r\n".utf8)
    private static let maximumHeader = 16_384

    private(set) var isUpgraded = false
    private var buffer = Data()
    private var fragments = Data()

    static func handshake(key: String) -> Data {
        Data(("GET / HTTP/1.1\r\nHost: localhost\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
              + "Sec-WebSocket-Key: \(key)\r\nSec-WebSocket-Version: 13\r\n\r\n").utf8)
    }

    static func randomKey() -> String {
        Data((0..<16).map { _ in UInt8.random(in: 0...255) }).base64EncodedString()
    }

    static func encode(opcode: UInt8, payload: Data, mask: [UInt8] = (0..<4).map { _ in UInt8.random(in: 0...255) }) -> Data {
        var frame = Data([0x80 | opcode])
        switch payload.count {
        case ..<126:
            frame.append(0x80 | UInt8(payload.count))
        case ...0xFFFF:
            frame.append(0x80 | 126)
            frame.append(contentsOf: withUnsafeBytes(of: UInt16(payload.count).bigEndian, Array.init))
        default:
            frame.append(0x80 | 127)
            frame.append(contentsOf: withUnsafeBytes(of: UInt64(payload.count).bigEndian, Array.init))
        }
        frame.append(contentsOf: mask)
        frame.append(contentsOf: payload.enumerated().map { $0.element ^ mask[$0.offset % 4] })
        return frame
    }

    mutating func append(_ data: Data) throws -> [Frame] {
        buffer.append(data)
        if !isUpgraded, try !upgrade() { return [] }
        var frames: [Frame] = []
        while let frame = try nextFrame() { frames.append(frame) }
        return frames
    }

    private mutating func upgrade() throws -> Bool {
        guard let end = buffer.firstRange(of: Self.headerEnd) else {
            if buffer.count > Self.maximumHeader { throw CodecError.oversized }
            return false
        }
        let header = String(decoding: buffer[buffer.startIndex..<end.lowerBound], as: UTF8.self)
        let status = header.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        guard status.split(separator: " ").dropFirst().first == "101" else { throw CodecError.handshakeRejected(status) }
        buffer = Data(buffer[end.upperBound...])
        isUpgraded = true
        return true
    }

    private mutating func nextFrame() throws -> Frame? {
        while let (opcode, final, payload) = try nextPayload() {
            if let frame = try frame(opcode: opcode, final: final, payload: payload) { return frame }
        }
        return nil
    }

    private mutating func nextPayload() throws -> (opcode: UInt8, final: Bool, payload: Data)? {
        let bytes = [UInt8](buffer.prefix(14))
        guard bytes.count >= 2 else { return nil }
        let final = bytes[0] & 0x80 != 0
        let opcode = bytes[0] & 0x0F
        let masked = bytes[1] & 0x80 != 0
        var length = Int(bytes[1] & 0x7F)
        var offset = 2
        if length == 126 {
            guard bytes.count >= 4 else { return nil }
            length = Int(bytes[2]) << 8 | Int(bytes[3])
            offset = 4
        } else if length == 127 {
            guard bytes.count >= 10 else { return nil }
            guard bytes[2..<6].allSatisfy({ $0 == 0 }) else { throw CodecError.oversized }
            length = bytes[6..<10].reduce(0) { $0 << 8 | Int($1) }
            offset = 10
        }
        guard length >= 0, length <= RuntimeFraming.maximumMessage else { throw CodecError.oversized }
        let maskOffset = offset
        if masked { offset += 4 }
        guard buffer.count >= offset + length else { return nil }
        let start = buffer.startIndex
        var payload = Data(buffer[(start + offset)..<(start + offset + length)])
        if masked {
            let mask = [UInt8](buffer[(start + maskOffset)..<(start + maskOffset + 4)])
            payload = Data(payload.enumerated().map { $0.element ^ mask[$0.offset % 4] })
        }
        buffer = Data(buffer[(start + offset + length)...])
        return (opcode, final, payload)
    }

    private mutating func frame(opcode: UInt8, final: Bool, payload: Data) throws -> Frame? {
        switch opcode {
        case 0x0, 0x1, 0x2:
            fragments.append(payload)
            guard fragments.count <= RuntimeFraming.maximumMessage else { throw CodecError.oversized }
            guard final else { return nil }
            defer { fragments = Data() }
            return .text(fragments)
        case 0x8: return .close
        case 0x9: return .ping(payload)
        default: return nil
        }
    }
}

final class CodexRuntimeSocket: Sendable {
    let messages: AsyncStream<Data>
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "heka.codex.socket")
    private let continuation: AsyncStream<Data>.Continuation
    private let state = OSAllocatedUnfairLock(initialState: State())

    private struct State {
        var codec = CodexRuntimeWebSocketCodec()
        var ready: CheckedContinuation<Void, Error>?
        var closed = false
    }

    init(path: String) {
        connection = NWConnection(to: .unix(path: path), using: .tcp)
        (messages, continuation) = AsyncStream<Data>.makeStream(bufferingPolicy: .unbounded)
    }

    func open(timeout: Duration = .seconds(10)) async throws {
        let timer = Task { [weak self] in
            try await Task.sleep(for: timeout)
            self?.fail(AgentRuntimeError.protocolError(String(localized: "Codex did not answer in time.")))
        }
        defer { timer.cancel() }
        try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, Error>) in
            state.withLock { $0.ready = ready }
            connection.stateUpdateHandler = { [weak self] update in self?.handle(update) }
            connection.start(queue: queue)
        }
    }

    func send(_ text: Data) throws {
        guard !state.withLock({ $0.closed }) else { throw AgentRuntimeError.exited(nil) }
        write(CodexRuntimeWebSocketCodec.encode(opcode: 0x1, payload: text))
    }

    func close() {
        guard finish(nil) else { return }
        write(CodexRuntimeWebSocketCodec.encode(opcode: 0x8, payload: Data()))
        connection.cancel()
    }

    private func write(_ data: Data) {
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            if let error { self?.fail(error) }
        })
    }

    private func handle(_ update: NWConnection.State) {
        switch update {
        case .ready:
            write(CodexRuntimeWebSocketCodec.handshake(key: CodexRuntimeWebSocketCodec.randomKey()))
            receive()
        case .failed(let error), .waiting(let error):
            fail(error)
        case .cancelled:
            fail(nil)
        default:
            break
        }
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, complete, error in
            guard let self else { return }
            if let data, !data.isEmpty { consume(data) }
            if let error { fail(error) } else if complete { fail(nil) } else { receive() }
        }
    }

    private func consume(_ data: Data) {
        let result = state.withLock { state -> Result<([CodexRuntimeWebSocketCodec.Frame], CheckedContinuation<Void, Error>?), Error> in
            let wasUpgraded = state.codec.isUpgraded
            do {
                let frames = try state.codec.append(data)
                var ready: CheckedContinuation<Void, Error>?
                if !wasUpgraded, state.codec.isUpgraded { ready = state.ready; state.ready = nil }
                return .success((frames, ready))
            } catch {
                return .failure(error)
            }
        }
        switch result {
        case .failure(let error):
            fail(error)
        case .success(let (frames, ready)):
            ready?.resume()
            frames.forEach(deliver)
        }
    }

    private func deliver(_ frame: CodexRuntimeWebSocketCodec.Frame) {
        switch frame {
        case .text(let payload): continuation.yield(payload)
        case .ping(let payload): write(CodexRuntimeWebSocketCodec.encode(opcode: 0xA, payload: payload))
        case .close: fail(nil)
        }
    }

    private func fail(_ error: Error?) {
        guard finish(error) else { return }
        connection.cancel()
    }

    @discardableResult
    private func finish(_ error: Error?) -> Bool {
        let ready = state.withLock { state -> CheckedContinuation<Void, Error>?? in
            guard !state.closed else { return .none }
            state.closed = true
            defer { state.ready = nil }
            return .some(state.ready)
        }
        guard let ready else { return false }
        ready?.resume(throwing: error as? AgentRuntimeError ?? AgentRuntimeError.exited(error?.localizedDescription))
        continuation.finish()
        return true
    }
}
