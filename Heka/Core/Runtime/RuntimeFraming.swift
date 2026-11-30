import Foundation

enum RuntimeFraming: Sendable {
    case lines
    case contentLength

    static let maximumMessage = 64 * 1024 * 1024

    func encode(_ payload: Data) -> Data {
        switch self {
        case .lines:
            payload + Data([0x0A])
        case .contentLength:
            Data("Content-Length: \(payload.count)\r\n\r\n".utf8) + payload
        }
    }
}

struct RuntimeFrameDecoder: Sendable {
    enum DecodeError: Error, Equatable {
        case oversized, malformedHeader
    }

    let framing: RuntimeFraming
    private var buffer = Data()

    init(framing: RuntimeFraming) {
        self.framing = framing
    }

    mutating func append(_ data: Data) throws -> [Data] {
        buffer.append(data)
        var frames: [Data] = []
        while let frame = try nextFrame() { frames.append(frame) }
        if buffer.count > RuntimeFraming.maximumMessage { throw DecodeError.oversized }
        return frames
    }

    private mutating func nextFrame() throws -> Data? {
        switch framing {
        case .lines: nextLine()
        case .contentLength: try nextContentLengthFrame()
        }
    }

    private mutating func nextLine() -> Data? {
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<newline]
            buffer = Data(buffer[buffer.index(after: newline)...])
            let trimmed = line.last == 0x0D ? line.dropLast() : line
            if !trimmed.isEmpty { return Data(trimmed) }
        }
        return nil
    }

    private mutating func nextContentLengthFrame() throws -> Data? {
        guard let separator = buffer.firstRange(of: Data("\r\n\r\n".utf8)) else { return nil }
        let header = String(decoding: buffer[buffer.startIndex..<separator.lowerBound], as: UTF8.self)
        guard let length = Self.contentLength(in: header) else { throw DecodeError.malformedHeader }
        guard length <= RuntimeFraming.maximumMessage else { throw DecodeError.oversized }
        let bodyStart = separator.upperBound
        guard buffer.distance(from: bodyStart, to: buffer.endIndex) >= length else { return nil }
        let bodyEnd = buffer.index(bodyStart, offsetBy: length)
        let body = Data(buffer[bodyStart..<bodyEnd])
        buffer = Data(buffer[bodyEnd...])
        return body
    }

    private static func contentLength(in header: String) -> Int? {
        header.split(whereSeparator: \.isNewline).lazy.compactMap { line -> Int? in
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length" else { return nil }
            return Int(parts[1].trimmingCharacters(in: .whitespaces))
        }.first
    }
}
