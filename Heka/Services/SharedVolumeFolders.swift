import Foundation

enum SharedVolumeSource: Equatable, Sendable {
    case managed
    case folder(URL)
}

enum SharedVolumeFolderError: LocalizedError, Equatable {
    case notFolder(String)
    case wholeDisk
    case wholeHome
    case insideEnvironments(String)
    case containsEnvironments(String)
    case insideApplicationSupport(String)
    case overlapsSharedVolume(String)
    case alreadyExists(String)

    var errorDescription: String? {
        switch self {
        case .notFolder(let path): String(localized: "This isn’t a folder: \(path)")
        case .wholeDisk: String(localized: "Sharing the whole disk isn’t allowed. Choose a folder.")
        case .wholeHome: String(localized: "Sharing your whole home folder isn’t allowed. Choose a folder inside it.")
        case .insideEnvironments(let path): String(localized: "This folder belongs to an environment (\(path)). Choose another one.")
        case .containsEnvironments(let path): String(localized: "This folder contains Heka’s environments (\(path)). Choose another one.")
        case .insideApplicationSupport(let path): String(localized: "This folder belongs to Heka (\(path)). Choose another one.")
        case .overlapsSharedVolume(let name): String(localized: "This folder overlaps the shared volume “\(name)”. Choose another one.")
        case .alreadyExists(let path): String(localized: "A folder already exists at \(path). Choose another name.")
        }
    }
}

enum SharedVolumeFolders {
    static func managedFolder(named name: String, in applicationDirectory: URL = WorkspaceDisk.applicationDirectory) -> URL {
        EnvironmentDisk.sharedVolumesDirectory(in: applicationDirectory).appendingPathComponent(name, isDirectory: true)
    }

    static func isManaged(_ path: String, in applicationDirectory: URL = WorkspaceDisk.applicationDirectory) -> Bool {
        let root = resolved(EnvironmentDisk.sharedVolumesDirectory(in: applicationDirectory))
        return resolved(URL(fileURLWithPath: path)).hasPrefix(root + "/")
    }

    static func validate(_ folder: URL, applicationDirectory: URL = WorkspaceDisk.applicationDirectory,
                         hostHome: URL = FileManager.default.homeDirectoryForCurrentUser,
                         sharedVolumes: [SharedVolume] = [], isManaged: Bool = false) throws {
        let path = resolved(folder)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw SharedVolumeFolderError.notFolder(path)
        }
        guard path != "/" else { throw SharedVolumeFolderError.wholeDisk }
        guard path != resolved(hostHome) else { throw SharedVolumeFolderError.wholeHome }
        let environments = resolved(EnvironmentDisk.environmentsDirectory(in: applicationDirectory))
        guard path != environments, !path.hasPrefix(environments + "/") else { throw SharedVolumeFolderError.insideEnvironments(path) }
        guard !environments.hasPrefix(path + "/") else { throw SharedVolumeFolderError.containsEnvironments(path) }
        let application = resolved(applicationDirectory)
        let managedRoot = resolved(EnvironmentDisk.sharedVolumesDirectory(in: applicationDirectory))
        if EnvironmentPathGuard.isPath(path, inside: application), !(isManaged && path.hasPrefix(managedRoot + "/")) {
            throw SharedVolumeFolderError.insideApplicationSupport(path)
        }
        for volume in sharedVolumes {
            let other = resolved(URL(fileURLWithPath: volume.hostPath))
            if EnvironmentPathGuard.isPath(path, inside: other) || EnvironmentPathGuard.isPath(other, inside: path) {
                throw SharedVolumeFolderError.overlapsSharedVolume(volume.name)
            }
        }
    }

    static func mountable(_ volumes: [SharedVolume], applicationDirectory: URL = WorkspaceDisk.applicationDirectory,
                          hostHome: URL = FileManager.default.homeDirectoryForCurrentUser) -> [SharedVolume] {
        volumes.compactMap { volume in
            let folder = URL(fileURLWithPath: volume.hostPath)
            guard (try? validate(folder, applicationDirectory: applicationDirectory, hostHome: hostHome, isManaged: volume.isManaged)) != nil else {
                return nil
            }
            var mounted = volume
            mounted.hostPath = resolved(folder)
            return mounted
        }
    }

    static func createManaged(named name: String, in applicationDirectory: URL = WorkspaceDisk.applicationDirectory) throws -> URL {
        let folder = managedFolder(named: name, in: applicationDirectory)
        let fm = FileManager.default
        guard !fm.fileExists(atPath: folder.path) else { throw SharedVolumeFolderError.alreadyExists(folder.path) }
        try fm.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true,
                               attributes: [.posixPermissions: EnvironmentDisk.privateFolderPermissions])
        try fm.createDirectory(at: folder, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: EnvironmentDisk.privateFolderPermissions])
        try fm.setAttributes([.posixPermissions: EnvironmentDisk.privateFolderPermissions], ofItemAtPath: folder.path)
        return folder
    }

    private static func resolved(_ url: URL) -> String {
        EnvironmentPathGuard.canonical(url.path) ?? url.standardizedFileURL.path
    }
}
