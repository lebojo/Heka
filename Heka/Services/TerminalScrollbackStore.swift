import Foundation
import OSLog

nonisolated struct TerminalScrollbackStore: Sendable {
    struct SaveFailure: LocalizedError {
        let path: String
        let reason: String

        var errorDescription: String? {
            String(localized: "The content of a terminal couldn’t be saved to \(path). \(reason)")
        }
    }

    private static let logger = Logger(subsystem: "ch.jordanchap.heka", category: "scrollback")
    private static let fileExtension = "scrollback"

    let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    func fileURL(for id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension(Self.fileExtension)
    }

    func load(_ id: UUID) -> TerminalScrollback? {
        let url = fileURL(for: id)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            let size = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
            guard size <= TerminalScrollback.maximumFileBytes + 1024 else { throw TerminalScrollback.Failure.tooLarge }
            return try TerminalScrollback.decode(Data(contentsOf: url))
        } catch {
            Self.logger.error("Dropped unreadable saved terminal content \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            delete(id)
            return nil
        }
    }

    func write(_ data: Data, for id: UUID) throws {
        let manager = FileManager.default
        let target = fileURL(for: id)
        let temporary = directory.appendingPathComponent(".\(id.uuidString).tmp")
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            guard manager.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            guard rename(temporary.path, target.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        } catch {
            try? manager.removeItem(at: temporary)
            throw SaveFailure(path: directory.path, reason: error.localizedDescription)
        }
    }

    func delete(_ id: UUID) {
        try? FileManager.default.removeItem(at: fileURL(for: id))
    }

    func prune(keeping ids: Set<UUID>) {
        for entry in files() where !ids.contains(entry.id) { delete(entry.id) }
        let temporaries = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for url in temporaries where url.pathExtension == "tmp" { try? FileManager.default.removeItem(at: url) }
    }

    func limitTotalSize(protecting ids: Set<UUID>, maximumBytes: Int = TerminalScrollback.maximumTotalBytes) {
        var entries = files()
        var total = entries.reduce(0) { $0 + $1.size }
        guard total > maximumBytes else { return }
        entries.sort { ($0.modified, $0.id.uuidString) < ($1.modified, $1.id.uuidString) }
        for entry in entries where total > maximumBytes && !ids.contains(entry.id) {
            delete(entry.id)
            total -= entry.size
        }
    }

    @concurrent func deleteAll() async {
        try? FileManager.default.removeItem(at: directory)
    }

    private func files() -> [(id: UUID, size: Int, modified: Date)] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? []
        return urls.compactMap { url in
            guard url.pathExtension == Self.fileExtension, let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                  let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            return (id, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast)
        }
    }
}
