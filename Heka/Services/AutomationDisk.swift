import Foundation

enum AutomationDisk {
    static let fileName = "automations.json"

    static var fileURL: URL { WorkspaceDisk.applicationDirectory.appendingPathComponent(fileName) }

    static func load(from url: URL) throws -> AutomationFile {
        guard FileManager.default.fileExists(atPath: url.path) else { return AutomationFile() }
        let file = try JSONDecoder().decode(AutomationFile.self, from: Data(contentsOf: url))
        guard file.version <= AutomationFile.currentVersion else {
            throw WorkspaceError(message: String(localized: "These automations were saved by a newer version of Heka."))
        }
        return file
    }

    static func save(_ file: AutomationFile, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(file).write(to: url, options: .atomic)
    }
}

actor AutomationWriter {
    private let fileURL: URL
    private var writtenRevision: UInt64 = 0

    init(fileURL: URL) { self.fileURL = fileURL }

    func write(_ snapshot: AutomationFile, revision: UInt64) throws {
        guard revision > writtenRevision else { return }
        try AutomationDisk.save(snapshot, to: fileURL)
        writtenRevision = revision
    }
}
