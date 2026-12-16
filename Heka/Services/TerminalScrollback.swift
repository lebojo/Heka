import Foundation

nonisolated struct TerminalScrollback: Equatable, Sendable {
    enum Failure: LocalizedError, Equatable {
        case tooLarge
        case missingHeader
        case invalidHeader
        case invalidBody
        case unsafeBody

        var errorDescription: String? {
            switch self {
            case .tooLarge: "the file is larger than the limit"
            case .missingHeader: "the header is missing"
            case .invalidHeader: "the header is invalid"
            case .invalidBody: "the content does not match its header"
            case .unsafeBody: "the content contains control sequences Heka never writes"
            }
        }
    }

    private struct Header: Codable {
        var format: Int
        var savedAt: Date
        var columns: Int
        var rows: Int
        var bytes: Int
    }

    static let format = 1
    static let maximumFileBytes = 2_000_000
    static let maximumTotalBytes = 32_000_000
    private static let headerAllowance = 512
    private static let resetPrefix = Array("\u{1b}[0m\r".utf8)
    private static let rowBreak: [UInt8] = [13, 10]

    let savedAt: Date
    let columns: Int
    let rows: Int
    let body: [UInt8]

    var replay: [UInt8] {
        let date = savedAt.formatted(date: .abbreviated, time: .shortened)
        let marker = "\u{1b}[2m" + String(localized: "— restored from \(date) —") + "\u{1b}[0m"
        return body + Array(("\r\n" + marker + "\r\n").utf8)
    }

    static func encode(ansi: String, columns: Int, rows: Int, savedAt: Date, maximumLines: Int,
                       maximumBytes: Int = maximumFileBytes) -> Data? {
        guard let body = trimmed(Array(ansi.utf8), maximumLines: maximumLines, maximumBytes: maximumBytes) else { return nil }
        let header = Header(format: format, savedAt: savedAt, columns: columns, rows: rows, bytes: body.count)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        guard var data = try? encoder.encode(header) else { return nil }
        data.append(10)
        data.append(contentsOf: body)
        return data
    }

    static func decode(_ data: Data) throws -> TerminalScrollback {
        guard data.count <= maximumFileBytes + headerAllowance else { throw Failure.tooLarge }
        guard let newline = data.firstIndex(of: 10) else { throw Failure.missingHeader }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let header = try? decoder.decode(Header.self, from: data[data.startIndex..<newline]),
              header.format == format, (1...1000).contains(header.columns), (1...1000).contains(header.rows) else { throw Failure.invalidHeader }
        let body = Array(data[data.index(after: newline)...])
        guard body.count == header.bytes, body.count <= maximumFileBytes, !body.isEmpty,
              String(validating: body, as: UTF8.self) != nil else { throw Failure.invalidBody }
        guard isSafe(body) else { throw Failure.unsafeBody }
        return TerminalScrollback(savedAt: header.savedAt, columns: header.columns, rows: header.rows, body: body)
    }

    static func trimmed(_ ansi: [UInt8], maximumLines: Int, maximumBytes: Int) -> [UInt8]? {
        var end = ansi.count
        while end >= 2, ansi[end - 2] == 13, ansi[end - 1] == 10 { end -= 2 }
        var starts = [0]
        var index = 0
        while index + 1 < end {
            if ansi[index] == 13, ansi[index + 1] == 10 {
                starts.append(index + 2)
                index += 2
            } else {
                index += 1
            }
        }
        var first = max(0, starts.count - max(1, maximumLines))
        while first < starts.count, end - starts[first] + (first == 0 ? 0 : resetPrefix.count) > maximumBytes { first += 1 }
        guard first < starts.count, starts[first] < end else { return nil }
        let kept = ansi[starts[first]..<end]
        let result = first == 0 ? Array(kept) : resetPrefix + kept
        return hasContent(result) ? result : nil
    }

    static func isSafe(_ bytes: [UInt8]) -> Bool {
        var index = 0
        let count = bytes.count
        while index < count {
            let byte = bytes[index]
            switch byte {
            case 0x1b:
                guard let next = escapeSequenceEnd(bytes, from: index) else { return false }
                index = next
            case 13, 10:
                index += 1
            case 0..<0x20, 0x7f:
                return false
            case 0xc2 where index + 1 < count && (0x80...0x9f).contains(bytes[index + 1]):
                return false
            default:
                index += 1
            }
        }
        return true
    }

    private static func hasContent(_ bytes: [UInt8]) -> Bool {
        guard let index = escapeFreeIndex(bytes) else { return false }
        return index < bytes.count
    }

    private static func escapeFreeIndex(_ bytes: [UInt8]) -> Int? {
        var index = 0
        while index < bytes.count {
            switch bytes[index] {
            case 0x1b:
                guard let next = escapeSequenceEnd(bytes, from: index) else { return nil }
                index = next
            case 13, 10, 0x20:
                index += 1
            default:
                return index
            }
        }
        return index
    }

    private static func escapeSequenceEnd(_ bytes: [UInt8], from start: Int) -> Int? {
        var index = start + 1
        guard index < bytes.count, bytes[index] == UInt8(ascii: "[") else { return nil }
        index += 1
        let isPrivate = index < bytes.count && bytes[index] == UInt8(ascii: "?")
        if isPrivate { index += 1 }
        let parametersStart = index
        while index < bytes.count, (0x30...0x3b).contains(bytes[index]) { index += 1 }
        guard index < bytes.count, index - parametersStart <= 256 else { return nil }
        let final = bytes[index]
        let allowed: Bool
        if isPrivate {
            allowed = (final == UInt8(ascii: "h") || final == UInt8(ascii: "l")) && bytes[parametersStart..<index].elementsEqual("7".utf8)
        } else {
            allowed = "mCGXP@".utf8.contains(final)
        }
        return allowed ? index + 1 : nil
    }
}
