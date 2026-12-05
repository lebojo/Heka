import Foundation
import Darwin

enum EnvironmentDiskError: LocalizedError, Equatable {
    case newerVersion(Int)
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .newerVersion: String(localized: "These environments were saved by a newer version of Heka.")
        case .writeFailed(let detail): String(localized: "Couldn’t save the environments: \(detail)")
        }
    }
}

enum EnvironmentDisk {
    static let fileName = "environments.json"
    static let privateFolderPermissions = 0o700
    static let privateFilePermissions = 0o600

    private struct VersionProbe: Decodable {
        let version: Int?
    }

    static var fileURL: URL { fileURL(in: WorkspaceDisk.applicationDirectory) }

    static func fileURL(in applicationDirectory: URL) -> URL {
        applicationDirectory.appendingPathComponent(fileName)
    }

    static var environmentsDirectory: URL { environmentsDirectory(in: WorkspaceDisk.applicationDirectory) }

    static func environmentsDirectory(in applicationDirectory: URL) -> URL {
        applicationDirectory.appendingPathComponent("Environments", isDirectory: true)
    }

    static var sharedVolumesDirectory: URL { sharedVolumesDirectory(in: WorkspaceDisk.applicationDirectory) }

    static func sharedVolumesDirectory(in applicationDirectory: URL) -> URL {
        applicationDirectory.appendingPathComponent("Shared", isDirectory: true)
    }

    static func root(for id: UUID, in applicationDirectory: URL = WorkspaceDisk.applicationDirectory) -> URL {
        environmentsDirectory(in: applicationDirectory).appendingPathComponent(id.uuidString, isDirectory: true)
    }

    static func home(for id: UUID, in applicationDirectory: URL = WorkspaceDisk.applicationDirectory) -> URL {
        root(for: id, in: applicationDirectory).appendingPathComponent("home", isDirectory: true)
    }

    static func mailbox(for id: UUID, in applicationDirectory: URL = WorkspaceDisk.applicationDirectory) -> URL {
        root(for: id, in: applicationDirectory).appendingPathComponent("mailbox", isDirectory: true)
    }

    static func homeSubdirectories(for id: UUID, in applicationDirectory: URL = WorkspaceDisk.applicationDirectory) -> [URL] {
        let home = home(for: id, in: applicationDirectory)
        return ["Developer", ".heka", ".cache/heka"].map { home.appendingPathComponent($0, isDirectory: true) }
    }

    static func worktreeFolders(for ids: [UUID], in applicationDirectory: URL = WorkspaceDisk.applicationDirectory) -> [URL] {
        ids.filter { $0 != HekaEnvironment.mainID }.map { id in
            home(for: id, in: applicationDirectory).appendingPathComponent(".heka", isDirectory: true)
        }
    }

    static func load(from url: URL = fileURL) throws -> EnvironmentConfiguration {
        guard FileManager.default.fileExists(atPath: url.path) else { return EnvironmentConfiguration() }
        let data = try Data(contentsOf: url)
        let version = try JSONDecoder().decode(VersionProbe.self, from: data).version ?? EnvironmentConfiguration.currentVersion
        guard version <= EnvironmentConfiguration.currentVersion else { throw EnvironmentDiskError.newerVersion(version) }
        return try JSONDecoder().decode(EnvironmentConfiguration.self, from: data)
    }

    static func save(_ configuration: EnvironmentConfiguration, to url: URL = fileURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try writePrivately(try encoder.encode(configuration), to: url)
    }

    static func prepareHome(for id: UUID, in applicationDirectory: URL = WorkspaceDisk.applicationDirectory) throws {
        let home = home(for: id, in: applicationDirectory)
        let folders = [environmentsDirectory(in: applicationDirectory), root(for: id, in: applicationDirectory),
                       home, mailbox(for: id, in: applicationDirectory)]
        for folder in folders { try createPrivateFolder(folder) }
        for folder in homeSubdirectories(for: id, in: applicationDirectory) { try createGuestFolder(folder, in: home) }
    }

    static func createGuestFolder(_ url: URL, in home: URL) throws {
        guard url.path.hasPrefix(home.path + "/") else { throw EnvironmentDiskError.writeFailed(url.path) }
        var directory = open(home.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard directory >= 0 else { throw EnvironmentDiskError.writeFailed(String(cString: strerror(errno))) }
        defer { close(directory) }
        for component in url.path.dropFirst(home.path.count).split(separator: "/").map(String.init) {
            if mkdirat(directory, component, mode_t(privateFolderPermissions)) != 0, errno != EEXIST {
                throw EnvironmentDiskError.writeFailed(String(cString: strerror(errno)))
            }
            let next = openat(directory, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard next >= 0 else { return }
            close(directory)
            directory = next
        }
        fchmod(directory, mode_t(privateFolderPermissions))
    }

    private static func createPrivateFolder(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: privateFolderPermissions])
        try FileManager.default.setAttributes([.posixPermissions: privateFolderPermissions], ofItemAtPath: url.path)
    }

    private static func writePrivately(_ data: Data, to url: URL) throws {
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, mode_t(privateFilePermissions))
        guard descriptor >= 0 else { throw EnvironmentDiskError.writeFailed(String(cString: strerror(errno))) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        do {
            guard fchmod(descriptor, mode_t(privateFilePermissions)) == 0 else { throw EnvironmentDiskError.writeFailed(String(cString: strerror(errno))) }
            try handle.write(contentsOf: data)
            try handle.synchronize()
            try handle.close()
            guard rename(temporary.path, url.path) == 0 else { throw EnvironmentDiskError.writeFailed(String(cString: strerror(errno))) }
        } catch {
            unlink(temporary.path)
            throw error
        }
    }
}
