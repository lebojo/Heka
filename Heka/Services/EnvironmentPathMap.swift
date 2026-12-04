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
