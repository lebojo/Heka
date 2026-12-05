import Darwin
import Foundation

struct EnvironmentPathMap: Equatable, Sendable {
    struct Mount: Equatable, Hashable, Sendable {
        let containerPath: String
        let hostPath: String
    }

    static let containerHome = "/home/heka"
    static let identity = EnvironmentPathMap(mounts: [], isIdentity: true)
    static let unreachable = EnvironmentPathMap(mounts: [], isIdentity: false)

    let mounts: [Mount]
    let isIdentity: Bool

    private init(mounts: [Mount], isIdentity: Bool) {
        self.mounts = mounts
        self.isIdentity = isIdentity
    }

    init(hostHome: String, volumes: [(containerPath: String, hostPath: String)] = []) {
        let pairs = [(containerPath: Self.containerHome, hostPath: hostHome)] + volumes
        mounts = pairs.compactMap { pair in
            guard let container = Self.normalized(pair.containerPath), let host = Self.normalized(pair.hostPath) else { return nil }
            return Mount(containerPath: container, hostPath: host)
        }
        isIdentity = false
    }

    init(hostHome: String, environmentID: UUID, sharedVolumes: [SharedVolume]) {
        let visible = sharedVolumes.filter { $0.access[environmentID] != nil && SharedVolume.isValidName($0.name) }
        self.init(hostHome: hostHome, volumes: visible.map { (containerPath: $0.containerPath, hostPath: $0.hostPath) })
    }

    var containerHomeHostPath: String? { hostPath(forContainer: Self.containerHome) }

    func containerPath(forHost path: String) -> String? {
        guard !isIdentity else { return path }
        return translate(path, from: \.hostPath, to: \.containerPath)
    }

    func hostPath(forContainer path: String) -> String? {
        guard !isIdentity else { return path }
        return translate(path, from: \.containerPath, to: \.hostPath)
    }

    private func translate(_ path: String, from source: KeyPath<Mount, String>, to destination: KeyPath<Mount, String>) -> String? {
        guard let path = Self.normalized(path) else { return nil }
        let match = mounts
            .filter { Self.path(path, isInside: $0[keyPath: source]) }
            .max { $0[keyPath: source].count < $1[keyPath: source].count }
        guard let match else { return nil }
        let root = match[keyPath: source]
        let remainder = path.dropFirst(root == "/" ? 1 : root.count)
        let target = match[keyPath: destination]
        if remainder.isEmpty { return target }
        return (target == "/" ? "" : target) + (remainder.hasPrefix("/") ? remainder : "/" + remainder)
    }

    private static func path(_ path: String, isInside root: String) -> Bool {
        root == "/" || path == root || path.hasPrefix(root + "/")
    }

    static func normalized(_ path: String) -> String? {
        guard path.hasPrefix("/") else { return nil }
        var components: [Substring] = []
        for component in path.split(separator: "/", omittingEmptySubsequences: true) {
            switch component {
            case ".": continue
            case "..": if components.popLast() == nil { return nil }
            default: components.append(component)
            }
        }
        return "/" + components.joined(separator: "/")
    }
}

extension EnvironmentPathMap {
    var hostRoots: [String] { mounts.map(\.hostPath) }

    var stagingDirectory: String? {
        containerHomeHostPath.map(EnvironmentPathGuard.stagingDirectory(forHome:))
    }

    func confinedHostPath(_ path: String) -> String? {
        isIdentity ? path : EnvironmentPathGuard.confined(path, within: hostRoots)
    }

    func contents(of path: String, limit: Int) -> Data? {
        guard !isIdentity else { return try? Data(contentsOf: URL(fileURLWithPath: path)) }
        return EnvironmentPathGuard.contents(of: path, within: hostRoots, limit: limit)
    }

    func openFile(_ path: String) -> FileHandle? {
        guard !isIdentity else { return try? FileHandle(forReadingFrom: URL(fileURLWithPath: path)) }
        return EnvironmentPathGuard.open(path, within: hostRoots)
    }

    func databaseSnapshot(of path: String) -> EnvironmentDatabaseSnapshot? {
        guard let stagingDirectory else { return nil }
        return EnvironmentDatabaseSnapshot(path, within: hostRoots, staging: stagingDirectory)
    }
}

final class EnvironmentDatabaseSnapshot {
    let url: URL
    private let folder: String

    init?(_ path: String, within roots: [String], staging: String) {
        let name = (path as NSString).lastPathComponent
        guard let folder = EnvironmentPathGuard.StagingFolder(in: staging) else { return nil }
        defer { close(folder.descriptor) }
        self.folder = folder.path
        url = URL(fileURLWithPath: folder.path).appendingPathComponent(name)
        guard EnvironmentPathGuard.link(path, within: roots, into: folder.descriptor, as: name) == .linked,
              EnvironmentPathGuard.link(path + "-wal", within: roots, into: folder.descriptor, as: name + "-wal") != .refused else {
            try? FileManager.default.removeItem(atPath: folder.path)
            return nil
        }
    }

    deinit { try? FileManager.default.removeItem(atPath: folder) }
}

enum EnvironmentPathGuard {
    enum Link: Equatable {
        case linked
        case missing
        case refused
    }

    struct StagingFolder {
        let path: String
        let descriptor: Int32

        init?(in staging: String) {
            guard mkdir(staging, mode_t(0o700)) == 0 || errno == EEXIST else { return nil }
            let parent = Darwin.open(staging, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard parent >= 0 else { return nil }
            defer { close(parent) }
            let name = UUID().uuidString
            guard mkdirat(parent, name, mode_t(0o700)) == 0 else { return nil }
            let descriptor = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard descriptor >= 0 else { return nil }
            path = staging + "/" + name
            self.descriptor = descriptor
        }
    }

    private struct Parent {
        let directory: Int32
        let name: String
    }

    static func stagingDirectory(forHome home: String) -> String {
        (home as NSString).deletingLastPathComponent + "/staging"
    }

    static func canonical(_ path: String) -> String? {
        guard let normalized = EnvironmentPathMap.normalized(path) else { return nil }
        var existing = normalized
        var missing: [String] = []
        while true {
            if let resolved = realpath(existing) {
                return missing.reversed().reduce(resolved) { $0 == "/" ? "/" + $1 : $0 + "/" + $1 }
            }
            guard errno == ENOENT || errno == ENOTDIR, existing != "/" else { return nil }
            var info = stat()
            guard lstat(existing, &info) != 0 else { return nil }
            missing.append((existing as NSString).lastPathComponent)
            existing = (existing as NSString).deletingLastPathComponent
        }
    }

    static func realpath(_ path: String) -> String? {
        guard let resolved = Darwin.realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    static func isPath(_ path: String, inside root: String) -> Bool {
        root != "/" && (path == root || path.hasPrefix(root + "/"))
    }

    static func confined(_ path: String, within roots: [String]) -> String? {
        guard let resolved = canonical(path) else { return nil }
        let canonicalRoots = roots.compactMap { canonical($0) }
        return canonicalRoots.contains { isPath(resolved, inside: $0) } ? path : nil
    }

    static func open(_ path: String, within roots: [String]) -> FileHandle? {
        guard let parent = openParent(of: path, within: roots) else { return nil }
        let descriptor = openat(parent.directory, parent.name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        close(parent.directory)
        guard descriptor >= 0 else { return nil }
        var info = stat()
        let flags = fcntl(descriptor, F_GETFL)
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              flags >= 0, fcntl(descriptor, F_SETFL, flags & ~O_NONBLOCK) == 0 else {
            close(descriptor)
            return nil
        }
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    static func contents(of path: String, within roots: [String], limit: Int) -> Data? {
        guard let handle = open(path, within: roots) else { return nil }
        var info = stat()
        guard fstat(handle.fileDescriptor, &info) == 0, info.st_size <= limit,
              let data = try? handle.read(upToCount: limit + 1), data.count <= limit else { return nil }
        return data
    }

    static func link(_ path: String, within roots: [String], into folder: Int32, as name: String) -> Link {
        guard let parent = openParent(of: path, within: roots) else { return .refused }
        defer { close(parent.directory) }
        guard linkat(parent.directory, parent.name, folder, name, 0) == 0 else { return errno == ENOENT ? .missing : .refused }
        var info = stat()
        guard fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0, info.st_mode & S_IFMT == S_IFREG else {
            unlinkat(folder, name, 0)
            return .refused
        }
        return .linked
    }

    static func moveOut(_ path: String, below root: String, staging: String, _ dispose: (URL) throws -> Void) throws {
        guard let parent = openParent(of: path, within: [root]) else { throw POSIXError(.EPERM) }
        defer { close(parent.directory) }
        guard let folder = StagingFolder(in: staging) else { throw POSIXError(.EACCES) }
        defer {
            close(folder.descriptor)
            rmdir(folder.path)
        }
        guard renameat(parent.directory, parent.name, folder.descriptor, parent.name) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EPERM)
        }
        do {
            try dispose(URL(fileURLWithPath: folder.path).appendingPathComponent(parent.name))
        } catch {
            renameat(folder.descriptor, parent.name, parent.directory, parent.name)
            throw error
        }
    }

    static func hasSymbolicLink(in path: String, below root: String) -> Bool {
        guard let normalized = EnvironmentPathMap.normalized(path), let root = EnvironmentPathMap.normalized(root),
              isPath(normalized, inside: root) else { return true }
        var current = root
        for component in normalized.dropFirst(root.count).split(separator: "/") {
            current += "/" + component
            var info = stat()
            guard lstat(current, &info) == 0, info.st_mode & S_IFMT != S_IFLNK else { return true }
        }
        return false
    }

    private static func openParent(of path: String, within roots: [String]) -> Parent? {
        guard let normalized = EnvironmentPathMap.normalized(path) else { return nil }
        let candidates = roots.compactMap { root -> (root: String, relative: [Substring])? in
            for prefix in Set([EnvironmentPathMap.normalized(root), canonical(root)].compactMap { $0 }) where isPath(normalized, inside: prefix) {
                return (prefix, normalized.dropFirst(prefix.count).split(separator: "/"))
            }
            return nil
        }
        guard let match = candidates.min(by: { $0.relative.count < $1.relative.count }), let name = match.relative.last else { return nil }
        var directory = Darwin.open(match.root, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard directory >= 0 else { return nil }
        for component in match.relative.dropLast() {
            let next = openat(directory, String(component), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            close(directory)
            guard next >= 0 else { return nil }
            directory = next
        }
        return Parent(directory: directory, name: String(name))
    }
}
