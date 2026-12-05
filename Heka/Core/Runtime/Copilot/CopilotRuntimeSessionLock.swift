import Foundation

enum CopilotRuntimeSessionLock {
    static var stateDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: ".copilot/session-state", directoryHint: .isDirectory)
    }

    static func holders(of sessionID: String, in directory: URL = stateDirectory) -> [Int32] {
        lockedProcesses(of: sessionID, in: directory).filter(isAlive)
    }

    static func lockedProcesses(of sessionID: String, in directory: URL) -> [Int32] {
        let folder = directory.appending(path: sessionID, directoryHint: .isDirectory)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.compactMap(processIdentifier(inLockNamed:)).sorted()
    }

    static func processIdentifier(inLockNamed name: String) -> Int32? {
        let parts = name.split(separator: ".")
        guard parts.count == 3, parts[0] == "inuse", parts[2] == "lock" else { return nil }
        return Int32(parts[1])
    }

    static func ensureAvailable(_ sessionID: String, ownedBy server: Int32?, in directory: URL = stateDirectory) throws {
        try refuse(heldBy: holders(of: sessionID, in: directory).first { $0 != server })
    }

    static func refuse(heldBy holder: Int32?) throws {
        guard let holder else { return }
        throw AgentRuntimeError.protocolError(
            String(localized: "This Copilot session is already open in another Copilot process (PID \(String(holder))). Close it there first."))
    }

    private static func isAlive(_ pid: Int32) -> Bool {
        pid > 0 && (kill(pid, 0) == 0 || errno == EPERM)
    }
}
