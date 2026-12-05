import Darwin
import Foundation

enum ContainerMailbox {
    struct Pending: Sendable {
        let id: UUID
        let file: URL
    }

    struct Finished {
        private var ids: [UUID: Set<UUID>] = [:]

        mutating func insert(_ id: UUID, in environmentID: UUID) {
            ids[environmentID, default: []].insert(id)
        }

        mutating func unfinished(_ pending: [Pending], in environmentID: UUID) -> [Pending] {
            let present = Set(pending.map(\.id))
            let finished = ids[environmentID, default: []].intersection(present)
            ids[environmentID] = finished.isEmpty ? nil : finished
            return pending.filter { !finished.contains($0.id) }
        }
    }

    static let scanLimit = 4_096

    private static let temporaryExtensions: Set<String> = ["request", "tmp", "accepted", "stdout", "exit"]

    @concurrent static func drain(_ directory: URL, keeping active: Set<UUID>) async -> [Pending] {
        let names = entries(in: directory)
        removeStale(names, in: directory, keeping: active)
        return pending(names, in: directory)
    }

    static func pendingRequests(in directory: URL) -> [Pending] {
        pending(entries(in: directory), in: directory)
    }

    static func accept(_ id: UUID, timeout: Double, in directory: URL) {
        try? Data(String(Int(timeout.rounded(.up))).utf8).write(to: file("accepted", id, in: directory), options: .atomic)
    }

    static func reply(_ output: String, exitCode: Int32, to id: UUID, in directory: URL) throws {
        try Data(output.utf8).write(to: file("stdout", id, in: directory), options: .atomic)
        try Data(String(exitCode).utf8).write(to: file("exit", id, in: directory), options: .atomic)
    }

    static func isMissing(_ file: URL) -> Bool {
        var info = stat()
        return lstat(file.path, &info) != 0 && errno == ENOENT
    }

    static func replyMarker(for id: UUID, in directory: URL) -> URL {
        file("exit", id, in: directory)
    }

    static func removeStale(in directory: URL, keeping active: Set<UUID>) {
        removeStale(entries(in: directory), in: directory, keeping: active)
    }

    private static func pending(_ entries: [Entry], in directory: URL) -> [Pending] {
        entries.compactMap { entry in
            guard entry.isRegularFile, entry.name.hasSuffix(".request"),
                  let id = UUID(uuidString: String(entry.name.dropLast(".request".count))) else { return nil }
            return Pending(id: id, file: directory.appendingPathComponent(entry.name))
        }
    }

    private static func removeStale(_ entries: [Entry], in directory: URL, keeping active: Set<UUID>) {
        let expiry = Date.now.addingTimeInterval(-(BridgeRequest.longestResponseTimeout + 60)).timeIntervalSince1970
        for entry in entries where temporaryExtensions.contains((entry.name as NSString).pathExtension) {
            let stem = entry.name.split(separator: ".").first.flatMap { UUID(uuidString: String($0)) }
            guard stem.map({ !active.contains($0) }) ?? true else { continue }
            let path = directory.appendingPathComponent(entry.name).path
            var info = stat()
            guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, Double(info.st_mtimespec.tv_sec) < expiry else { continue }
            unlink(path)
        }
    }

    private struct Entry {
        let name: String
        let isRegularFile: Bool
    }

    private static func entries(in directory: URL) -> [Entry] {
        guard let stream = opendir(directory.path) else { return [] }
        defer { closedir(stream) }
        var entries: [Entry] = []
        while entries.count < scanLimit, let entry = readdir(stream) {
            let name = withUnsafeBytes(of: entry.pointee.d_name) { bytes in
                String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
            }
            guard name != ".", name != ".." else { continue }
            entries.append(Entry(name: name, isRegularFile: entry.pointee.d_type == UInt8(DT_REG)))
        }
        return entries
    }

    private static func file(_ kind: String, _ id: UUID, in directory: URL) -> URL {
        directory.appendingPathComponent("\(id.uuidString).\(kind)")
    }
}
