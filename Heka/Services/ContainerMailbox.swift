import Foundation

enum ContainerMailbox {
    struct Pending: Sendable {
        let id: UUID
        let file: URL
    }

    private static let temporaryExtensions: Set<String> = ["request", "tmp", "accepted", "stdout", "exit"]

    static func pendingRequests(in directory: URL) -> [Pending] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { file in
            guard file.pathExtension == "request", let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent) else { return nil }
            return Pending(id: id, file: file)
        }
    }

    static func accept(_ id: UUID, timeout: Double, in directory: URL) {
        try? Data(String(Int(timeout.rounded(.up))).utf8).write(to: file("accepted", id, in: directory), options: .atomic)
    }

    static func reply(_ output: String, exitCode: Int32, to id: UUID, in directory: URL) throws {
        try Data(output.utf8).write(to: file("stdout", id, in: directory), options: .atomic)
        try Data(String(exitCode).utf8).write(to: file("exit", id, in: directory), options: .atomic)
    }

    static func replyMarker(for id: UUID, in directory: URL) -> URL {
        file("exit", id, in: directory)
    }

    static func removeStale(in directory: URL, keeping active: Set<UUID>) {
        let expiry = Date.now.addingTimeInterval(-(BridgeRequest.longestResponseTimeout + 60))
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? []
        for file in files where temporaryExtensions.contains(file.pathExtension) || file.lastPathComponent.hasSuffix(".request.tmp") {
            let stem = file.lastPathComponent.split(separator: ".").first.flatMap { UUID(uuidString: String($0)) }
            guard stem.map({ !active.contains($0) }) ?? true,
                  let modified = try? file.resourceValues(forKeys: Set(keys)).contentModificationDate, modified < expiry else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }

    private static func file(_ kind: String, _ id: UUID, in directory: URL) -> URL {
        directory.appendingPathComponent("\(id.uuidString).\(kind)")
    }
}
