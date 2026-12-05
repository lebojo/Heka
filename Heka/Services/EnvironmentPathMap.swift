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

    func confinedHostPath(_ path: String) -> String? {
        isIdentity ? path : EnvironmentPathGuard.confined(path, within: hostRoots)
    }

    func contents(of path: String, limit: Int) -> Data? {
        guard !isIdentity else { return try? Data(contentsOf: URL(fileURLWithPath: path)) }
        return EnvironmentPathGuard.contents(of: path, within: hostRoots, limit: limit)
    }
}

enum EnvironmentPathGuard {
    static func canonical(_ path: String) -> String? {
        guard let normalized = EnvironmentPathMap.normalized(path) else { return nil }
        var existing = normalized
        var missing: [String] = []
        while true {
            if let resolved = realpath(existing) {
                return missing.reversed().reduce(resolved) { $0 == "/" ? "/" + $1 : $0 + "/" + $1 }
            }
            guard errno == ENOENT || errno == ENOTDIR, existing != "/" else { return nil }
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

    static func contents(of path: String, within roots: [String], limit: Int) -> Data? {
        guard let descriptor = openFile(path, within: roots) else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= limit,
              let data = try? handle.read(upToCount: limit + 1), data.count <= limit else { return nil }
        return data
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

    private static func openFile(_ path: String, within roots: [String]) -> Int32? {
        guard let normalized = EnvironmentPathMap.normalized(path) else { return nil }
        let candidates = roots.compactMap { root -> (root: String, relative: [Substring])? in
            for prefix in Set([EnvironmentPathMap.normalized(root), canonical(root)].compactMap { $0 }) where isPath(normalized, inside: prefix) {
                return (prefix, normalized.dropFirst(prefix.count).split(separator: "/"))
            }
            return nil
        }
        guard let match = candidates.min(by: { $0.relative.count < $1.relative.count }), let name = match.relative.last else { return nil }
        var directory = open(match.root, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard directory >= 0 else { return nil }
        for component in match.relative.dropLast() {
            let next = openat(directory, String(component), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            close(directory)
            guard next >= 0 else { return nil }
            directory = next
        }
        let descriptor = openat(directory, String(name), O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        close(directory)
        return descriptor >= 0 ? descriptor : nil
    }
}
