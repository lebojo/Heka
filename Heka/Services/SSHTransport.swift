import Darwin
import Foundation

struct SSHResult: Sendable {
    let status: Int32?
    let output: Data
    let message: String

    var text: String { String(decoding: output, as: UTF8.self) }
}

protocol SSHRunning: Sendable {
    func run(_ arguments: [String], executable: URL, timeout: TimeInterval, limit: Int) async throws -> SSHResult
}

struct ProcessSSHRunner: SSHRunning {
    func run(_ arguments: [String], executable: URL, timeout: TimeInterval, limit: Int) async throws -> SSHResult {
        do {
            let output = try await CommandRunner.output(executable, arguments, at: "/", timeout: timeout, limit: limit, readOnly: false,
                                                        overflow: .truncate)
            return SSHResult(status: 0, output: output.data, message: "")
        } catch let error as ReadCommandError {
            return SSHResult(status: error.status?.exitCode, output: Data(), message: error.message)
        }
    }
}

struct SSHTransport: Equatable, Sendable {
    static let executable = URL(fileURLWithPath: "/usr/bin/ssh")
    static let keyScan = URL(fileURLWithPath: "/usr/bin/ssh-keyscan")
    static let keyGen = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
    static let persistence = "10m"
    static let keepAliveInterval = 15
    static let connectTimeout = 10

    let spec: SSHSpec
    let controlDirectory: String

    var host: String { SSHDestination.host(of: spec.destination) }

    func arguments(running remoteCommand: String? = nil, tty: Bool = false, control: String? = nil) -> [String] {
        var arguments = ["-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=yes",
                         "-o", "ControlMaster=auto", "-o", "ControlPath=\(controlDirectory)/%C", "-o", "ControlPersist=\(Self.persistence)",
                         "-o", "ConnectTimeout=\(Self.connectTimeout)", "-o", "ServerAliveInterval=\(Self.keepAliveInterval)",
                         "-o", "ServerAliveCountMax=3", "-o", "ClearAllForwardings=yes", "-o", "LogLevel=ERROR"]
        if tty { arguments += ["-tt", "-e", "none"] }
        if let control { arguments += ["-O", control] }
        if let port = spec.port { arguments += ["-p", String(port)] }
        arguments += ["--", spec.destination]
        if let remoteCommand { arguments.append(remoteCommand) }
        return arguments
    }

    func configurationArguments() -> [String] {
        var arguments = ["-G"]
        if let port = spec.port { arguments += ["-p", String(port)] }
        return arguments + ["--", spec.destination]
    }
}

enum SSHControlDirectory {
    enum Failure: LocalizedError, Equatable {
        case unsafe(String)

        var errorDescription: String? {
            switch self {
            case .unsafe(let path): String(localized: "Heka can’t use \(path) for its SSH connections because it isn’t a private folder that you own. Remove it and try again.")
            }
        }
    }

    static func path(user: uid_t = getuid()) -> String { "/tmp/heka-ssh-\(user)" }

    static func prepare(at path: String = path(), user: uid_t = getuid()) throws -> String {
        if mkdir(path, 0o700) != 0, errno != EEXIST { throw Failure.unsafe(path) }
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == user, info.st_mode & 0o077 == 0 else {
            throw Failure.unsafe(path)
        }
        return path
    }
}
