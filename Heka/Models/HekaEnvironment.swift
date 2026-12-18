import Foundation

struct HekaEnvironment: Identifiable, Codable, Equatable, Hashable, Sendable {
    enum Kind: Codable, Equatable, Hashable, Sendable {
        case host
        case container(ContainerSpec)
        case local
        case ssh(SSHSpec)

        private enum CodingKeys: String, CodingKey {
            case type, container, ssh
        }

        private enum KindType: String, Codable {
            case host, container, local, ssh
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            switch try values.decode(KindType.self, forKey: .type) {
            case .host: self = .host
            case .container: self = .container(try values.decode(ContainerSpec.self, forKey: .container))
            case .local: self = .local
            case .ssh: self = .ssh(try values.decode(SSHSpec.self, forKey: .ssh))
            }
        }

        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .host:
                try values.encode(KindType.host, forKey: .type)
            case .container(let spec):
                try values.encode(KindType.container, forKey: .type)
                try values.encode(spec, forKey: .container)
            case .local:
                try values.encode(KindType.local, forKey: .type)
            case .ssh(let spec):
                try values.encode(KindType.ssh, forKey: .type)
                try values.encode(spec, forKey: .ssh)
            }
        }
    }

    static let mainID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    static var main: HekaEnvironment {
        HekaEnvironment(id: mainID, name: String(localized: "This Mac"), symbol: .laptop, kind: .host)
    }

    var id = UUID()
    var name: String
    var symbol: SidebarSymbol? = nil
    var tint: SidebarTint? = nil
    var kind: Kind

    var isMain: Bool { id == Self.mainID }

    var container: ContainerSpec? {
        guard case .container(let spec) = kind else { return nil }
        return spec
    }

    var isContainer: Bool { container != nil }

    var isLocal: Bool { kind == .local }

    var runsOnThisMac: Bool {
        switch kind {
        case .host, .local: true
        case .container, .ssh: false
        }
    }

    var executionID: UUID { runsOnThisMac ? Self.mainID : id }

    var ssh: SSHSpec? {
        guard case .ssh(let spec) = kind else { return nil }
        return spec
    }

    var isSSH: Bool { ssh != nil }

    var displaySymbol: SidebarSymbol { symbol ?? (isContainer ? .cube : isSSH ? .server : isLocal ? .briefcase : .laptop) }
}

extension HekaEnvironment {
    init(localNamed name: String, id: UUID = UUID(), symbol: SidebarSymbol? = nil, tint: SidebarTint? = nil) {
        self.init(id: id, name: name, symbol: symbol, tint: tint, kind: .local)
    }

    init(containerNamed name: String, id: UUID = UUID(), image: String = ContainerSpec.defaultImage,
         symbol: SidebarSymbol? = nil, tint: SidebarTint? = nil) {
        self.init(id: id, name: name, symbol: symbol, tint: tint, kind: .container(ContainerSpec(environmentID: id, image: image)))
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        symbol = try? values.decodeIfPresent(SidebarSymbol.self, forKey: .symbol)
        tint = try? values.decodeIfPresent(SidebarTint.self, forKey: .tint)
        kind = try values.decode(Kind.self, forKey: .kind)
    }
}

struct ContainerSpec: Codable, Equatable, Hashable, Sendable {
    static let defaultImage = "docker.io/library/debian:bookworm-slim"
    static let defaultShell = "/bin/bash"
    static let user = "heka"

    var image: String
    var containerName: String
    var cpus: Int? = nil
    var memory: String? = nil
    var shell = ContainerSpec.defaultShell
    var variables: [String: String] = [:]
    var forwardsSSHAgent = false
    var skipsPermissions: Bool? = nil

    static func containerName(for id: UUID) -> String {
        "heka-env-" + id.uuidString.lowercased().prefix(8)
    }
}

extension ContainerSpec {
    init(environmentID: UUID, image: String = ContainerSpec.defaultImage) {
        self.init(image: image, containerName: Self.containerName(for: environmentID))
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        image = (try? values.decodeIfPresent(String.self, forKey: .image)) ?? Self.defaultImage
        containerName = try values.decode(String.self, forKey: .containerName)
        cpus = try? values.decodeIfPresent(Int.self, forKey: .cpus)
        memory = try? values.decodeIfPresent(String.self, forKey: .memory)
        shell = (try? values.decodeIfPresent(String.self, forKey: .shell)) ?? Self.defaultShell
        variables = (try? values.decodeIfPresent([String: String].self, forKey: .variables)) ?? [:]
        forwardsSSHAgent = (try? values.decodeIfPresent(Bool.self, forKey: .forwardsSSHAgent)) ?? false
        skipsPermissions = try? values.decodeIfPresent(Bool.self, forKey: .skipsPermissions)
    }
}

struct SSHSpec: Codable, Equatable, Hashable, Sendable {
    static let defaultPort = 22

    var destination: String
    var port: Int? = nil

    init(destination: String, port: Int? = nil) {
        self.destination = destination
        self.port = port
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        destination = try values.decode(String.self, forKey: .destination)
        port = try? values.decodeIfPresent(Int.self, forKey: .port)
    }

    var displayName: String { port.map { "\(destination):\($0)" } ?? destination }
}

enum SharedVolumeAccess: String, Codable, CaseIterable, Sendable {
    case readOnly, readWrite

    var isReadOnly: Bool { self == .readOnly }
}

struct SharedVolume: Identifiable, Codable, Equatable, Hashable, Sendable {
    static let mountRoot = "/shared"

    var id = UUID()
    var name: String
    var hostPath: String
    var isManaged = false
    var access: [UUID: SharedVolumeAccess] = [:]

    var containerPath: String { Self.mountRoot + "/" + name }

    func access(for environmentID: UUID) -> SharedVolumeAccess? { access[environmentID] }

    static func isValidName(_ name: String) -> Bool {
        guard !name.isEmpty, name != ".", name != "..", name.trimmingCharacters(in: .whitespacesAndNewlines) == name else { return false }
        return !name.unicodeScalars.contains { "/,:".unicodeScalars.contains($0) || CharacterSet.controlCharacters.contains($0) }
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, hostPath, isManaged, access
    }

    init(id: UUID = UUID(), name: String, hostPath: String, isManaged: Bool = false, access: [UUID: SharedVolumeAccess] = [:]) {
        self.id = id
        self.name = name
        self.hostPath = hostPath
        self.isManaged = isManaged
        self.access = access
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        hostPath = try values.decode(String.self, forKey: .hostPath)
        isManaged = (try? values.decodeIfPresent(Bool.self, forKey: .isManaged)) ?? false
        let stored = (try? values.decodeIfPresent([String: String].self, forKey: .access)) ?? [:]
        access = stored.compactMapValues(SharedVolumeAccess.init(rawValue:)).keyedByUUID
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(name, forKey: .name)
        try values.encode(hostPath, forKey: .hostPath)
        try values.encode(isManaged, forKey: .isManaged)
        try values.encode(access.mapValues(\.rawValue).keyedByUUIDString, forKey: .access)
    }
}

enum EnvironmentState: Codable, Equatable, Hashable, Sendable {
    case running, stopped, starting, stopping, missing
    case unavailable(String)

    var isRunning: Bool { self == .running }

    var isTransitioning: Bool { self == .starting || self == .stopping }
}

struct EnvironmentSummary: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: UUID
    var name: String
    var symbol: SidebarSymbol?
    var tint: SidebarTint?
    var isContainer: Bool
    var isLocal = false
    var isSSH = false
    var state: EnvironmentState
    var activeAgents: Int
}

extension EnvironmentSummary {
    init(environment: HekaEnvironment, state: EnvironmentState, activeAgents: Int = 0) {
        self.init(id: environment.id, name: environment.name, symbol: environment.symbol, tint: environment.tint,
                  isContainer: environment.isContainer, isLocal: environment.isLocal, isSSH: environment.isSSH, state: state, activeAgents: activeAgents)
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        symbol = try? values.decodeIfPresent(SidebarSymbol.self, forKey: .symbol)
        tint = try? values.decodeIfPresent(SidebarTint.self, forKey: .tint)
        isContainer = (try? values.decodeIfPresent(Bool.self, forKey: .isContainer)) ?? false
        isLocal = (try? values.decodeIfPresent(Bool.self, forKey: .isLocal)) ?? false
        isSSH = (try? values.decodeIfPresent(Bool.self, forKey: .isSSH)) ?? false
        state = (try? values.decodeIfPresent(EnvironmentState.self, forKey: .state)) ?? .stopped
        activeAgents = (try? values.decodeIfPresent(Int.self, forKey: .activeAgents)) ?? 0
    }
}

struct EnvironmentConfiguration: Codable, Equatable, Sendable {
    static let currentVersion = 1

    var version = EnvironmentConfiguration.currentVersion
    var environments: [HekaEnvironment] = []
    var sharedVolumes: [SharedVolume] = []
}

extension EnvironmentConfiguration {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decodeIfPresent(Int.self, forKey: .version) ?? Self.currentVersion
        environments = try values.decodeIfPresent([HekaEnvironment].self, forKey: .environments) ?? []
        sharedVolumes = try values.decodeIfPresent([SharedVolume].self, forKey: .sharedVolumes) ?? []
    }

    func environment(_ id: UUID) -> HekaEnvironment? {
        environments.first { $0.id == id }
    }

    func sharedVolumes(for environmentID: UUID) -> [SharedVolume] {
        sharedVolumes.filter { $0.access[environmentID] != nil }
    }
}
