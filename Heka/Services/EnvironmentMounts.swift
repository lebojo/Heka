import Foundation
import CryptoKit

enum EnvironmentMountsError: LocalizedError, Equatable {
    case notContainer(String)

    var errorDescription: String? {
        switch self {
        case .notContainer(let name): String(localized: "“\(name)” isn’t a container environment.")
        }
    }
}

enum EnvironmentMounts {
    static let mailboxTarget = "/opt/heka"
    static let environmentLabel = "heka.environment"
    static let fingerprintLabel = "heka.mounts"
    static let specLabel = "heka.spec"

    static func mounts(for environment: HekaEnvironment, sharedVolumes: [SharedVolume],
                       applicationDirectory: URL = WorkspaceDisk.applicationDirectory) throws -> [ContainerMount] {
        guard environment.isContainer else { throw EnvironmentMountsError.notContainer(environment.name) }
        let home = EnvironmentDisk.home(for: environment.id, in: applicationDirectory)
        let mailbox = EnvironmentDisk.mailbox(for: environment.id, in: applicationDirectory)
        let volumes = sharedVolumes
            .filter { $0.access[environment.id] != nil && SharedVolume.isValidName($0.name) }
            .sorted { $0.name < $1.name }
            .map { volume in
                ContainerMount(source: standardized(volume.hostPath), target: volume.containerPath,
                               readOnly: volume.access[environment.id]?.isReadOnly ?? true)
            }
        let mounts = [ContainerMount(source: standardized(home.path), target: EnvironmentPathMap.containerHome),
                      ContainerMount(source: standardized(mailbox.path), target: mailboxTarget)] + volumes
        for mount in mounts { _ = try ContainerArguments.mount(mount) }
        return mounts
    }

    static func fingerprint(_ mounts: [ContainerMount]) -> String {
        let lines = mounts
            .map { [$0.target, $0.source, $0.readOnly ? "ro" : "rw"].joined(separator: "\t") }
            .sorted()
            .joined(separator: "\n")
        let digest = SHA256.hash(data: Data(lines.utf8))
        return "v1-" + digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    static func specFingerprint(_ spec: ContainerSpec) -> String {
        let variables = spec.variables.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
        let lines = ([spec.image, spec.cpus.map(String.init) ?? "", spec.memory ?? "", spec.forwardsSSHAgent ? "ssh" : ""] + variables)
            .joined(separator: "\n")
        let digest = SHA256.hash(data: Data(lines.utf8))
        return "v1-" + digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    static func labels(for environment: HekaEnvironment, mounts: [ContainerMount]) -> [String: String] {
        var labels = [environmentLabel: environment.id.uuidString, fingerprintLabel: fingerprint(mounts)]
        if let spec = environment.container { labels[specLabel] = specFingerprint(spec) }
        return labels
    }

    private static func standardized(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.path
    }
}
