import Foundation

@main struct ScrollbackTests {
    static func require(_ condition: Bool, _ message: String) {
        precondition(condition, message)
    }

    static func rows(_ count: Int) -> String {
        (0..<count).map { "\u{1b}[31mline \($0)\u{1b}[0m" }.joined(separator: "\r\n")
    }

    static func main() throws {
        let prefix = "\u{1b}[0m\r"
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let ansi = prefix + rows(10) + "\r\n\r\n\r\n"

        let data = try! TerminalScrollback.encode(ansi: ansi, columns: 80, rows: 24, savedAt: date, maximumLines: 100).unwrap()
        let restored = try TerminalScrollback.decode(data)
        require(restored.columns == 80 && restored.rows == 24 && restored.savedAt == date, "Header round trip")
        require(String(decoding: restored.body, as: UTF8.self) == prefix + rows(10), "Trailing empty rows are dropped")
        let replay = String(decoding: restored.replay, as: UTF8.self)
        require(replay.hasPrefix(String(decoding: restored.body, as: UTF8.self) + "\r\n\u{1b}[2m"), "The separator follows the content")
        require(replay.hasSuffix("\u{1b}[0m\r\n"), "The separator ends its line")
        print("PASS scrollback round trip")

        let limited = TerminalScrollback.trimmed(Array(ansi.utf8), maximumLines: 3, maximumBytes: 1_000_000).map { String(decoding: $0, as: UTF8.self) }
        require(limited == prefix + "\u{1b}[31mline 7\u{1b}[0m\r\n\u{1b}[31mline 8\u{1b}[0m\r\n\u{1b}[31mline 9\u{1b}[0m", "The line cap keeps the end: \(String(describing: limited))")
        let bytes = Array(ansi.utf8)
        let capped = TerminalScrollback.trimmed(bytes, maximumLines: 100, maximumBytes: 70).map { String(decoding: $0, as: UTF8.self) } ?? ""
        require(capped.utf8.count <= 70 && capped.hasSuffix("line 9\u{1b}[0m") && capped.hasPrefix(prefix + "\u{1b}[31mline"), "The byte cap keeps the end: \(capped.debugDescription)")
        require(TerminalScrollback.trimmed(Array(("\u{1b}[31m" + String(repeating: "x", count: 500)).utf8), maximumLines: 10, maximumBytes: 100) == nil, "One row over the byte cap is not saved")
        require(TerminalScrollback.trimmed(Array((prefix + "\r\n\r\n").utf8), maximumLines: 10, maximumBytes: 100) == nil, "An empty buffer is not saved")
        print("PASS scrollback caps keep the end of the buffer")

        for (name, corrupt) in [("no header", Data("abc".utf8)), ("bad header", Data("{}\nabc".utf8)),
                                ("short body", data.dropLast(3)), ("empty", Data()),
                                ("too large", Data(repeating: 65, count: TerminalScrollback.maximumFileBytes + 1000))] {
            require((try? TerminalScrollback.decode(Data(corrupt))) == nil, "Corrupt input is rejected: \(name)")
        }
        var invalidUTF8 = Data("{\"format\":1,\"savedAt\":1,\"columns\":80,\"rows\":24,\"bytes\":2}\n".utf8)
        invalidUTF8.append(contentsOf: [0xff, 0xfe])
        require((try? TerminalScrollback.decode(invalidUTF8)) == nil, "Invalid UTF-8 is rejected")
        for hostile in ["\u{1b}[c", "\u{1b}[6n", "\u{1b}]52;c;AAAA\u{7}", "a\u{7}b", "\u{9b}c", "\u{1b}[?1049h", "\u{1b}[18t", "\u{1b}P1$r"] {
            require(!TerminalScrollback.isSafe(Array(hostile.utf8)), "Queries and control sequences are refused: \(hostile.debugDescription)")
        }
        require(TerminalScrollback.isSafe(Array("\u{1b}[38:2::1:2:3m\u{1b}[?7l\u{1b}[5G\u{3000}\r\u{1b}[2X\u{1b}[?7h\r\n\u{1b}[3P\u{1b}[@é".utf8)), "The sequences SwiftTerm exports are accepted")
        print("PASS corrupt and hostile files are refused")

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("heka-scrollback-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TerminalScrollbackStore(directory: directory.appendingPathComponent("Scrollback"))
        let (first, second, third) = (UUID(), UUID(), UUID())
        try store.write(data, for: first)
        try store.write(data, for: second)
        try store.write(data, for: third)
        let folder = try FileManager.default.attributesOfItem(atPath: store.directory.path)[.posixPermissions] as? Int
        let file = try FileManager.default.attributesOfItem(atPath: store.fileURL(for: first).path)[.posixPermissions] as? Int
        require(folder == 0o700 && file == 0o600, "Private permissions: \(String(describing: folder)) \(String(describing: file))")
        require(store.load(first)?.columns == 80, "A saved file loads")
        try store.write(Data("{}\nbad".utf8), for: second)
        require(store.load(second) == nil && !FileManager.default.fileExists(atPath: store.fileURL(for: second).path), "A corrupt file is skipped and deleted")
        try Data("junk".utf8).write(to: store.directory.appendingPathComponent("notes.txt"))
        store.prune(keeping: [first])
        require(FileManager.default.fileExists(atPath: store.fileURL(for: first).path) && !FileManager.default.fileExists(atPath: store.fileURL(for: third).path),
                "Files of terminals that no longer exist are deleted")
        require(FileManager.default.fileExists(atPath: store.directory.appendingPathComponent("notes.txt").path), "Foreign files stay")
        try store.write(data, for: second)
        store.limitTotalSize(protecting: [second], maximumBytes: data.count)
        require(store.load(second) != nil && store.load(first) == nil, "The overall cap drops the others first")
        let (old, middle, recent, pinned) = (UUID(), UUID(), UUID(), UUID())
        let capStore = TerminalScrollbackStore(directory: directory.appendingPathComponent("Capped"))
        for (offset, id) in [(-400.0, pinned), (-300, old), (-200, middle), (-100, recent)] {
            try capStore.write(data, for: id)
            try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(offset)], ofItemAtPath: capStore.fileURL(for: id).path)
        }
        capStore.limitTotalSize(protecting: [], maximumBytes: data.count * 4)
        require([old, middle, recent, pinned].allSatisfy { capStore.load($0) != nil }, "Nothing is deleted while the total is under the cap")
        capStore.limitTotalSize(protecting: [pinned], maximumBytes: data.count * 3)
        require(capStore.load(pinned) != nil && capStore.load(old) == nil && capStore.load(middle) != nil && capStore.load(recent) != nil,
                "Over the cap, the least recently saved goes first, never a protected one (the one being pinned)")
        capStore.limitTotalSize(protecting: [pinned], maximumBytes: data.count * 2)
        require(capStore.load(pinned) != nil && capStore.load(middle) == nil && capStore.load(recent) != nil, "Eviction continues in saving order until the total fits")
        let blocker = directory.appendingPathComponent("blocker")
        try Data().write(to: blocker)
        var failure = ""
        do { try TerminalScrollbackStore(directory: blocker).write(data, for: third) } catch { failure = error.localizedDescription }
        require(failure.contains(blocker.path), "A failed save names the folder: \(failure)")
        print("PASS store permissions, cleanup and cap")

        let big = TerminalScrollback.encode(ansi: prefix + rows(5000), columns: 120, rows: 40, savedAt: date, maximumLines: 5000)!
        let clock = ContinuousClock()
        let decoding = clock.measure { _ = try? TerminalScrollback.decode(big) }
        let trimming = clock.measure { _ = TerminalScrollback.trimmed(Array((prefix + rows(20000)).utf8), maximumLines: 5000, maximumBytes: 2_000_000) }
        print("BENCH 5000-row file: \(big.count) bytes, decode+validate \(decoding), trim of 20000 rows \(trimming)")
        require(decoding < .milliseconds(100), "Decoding stays far under a frame budget")
    }
}

private extension Optional {
    func unwrap() throws -> Wrapped {
        guard let self else { throw CocoaError(.fileReadUnknown) }
        return self
    }
}
