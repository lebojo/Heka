import Foundation
import os

final class FakeSSHRunner: SSHRunning {
    struct Call: Equatable {
        let executable: String
        let arguments: [String]

        var remoteCommand: String? {
            guard let index = arguments.firstIndex(of: "--"), arguments.count > index + 2 else { return nil }
            return arguments[index + 2]
        }
    }

    private let state = OSAllocatedUnfairLock(initialState: (calls: [Call](), delay: Duration.zero))
    let handler: @Sendable (Call) -> SSHResult

    init(handler: @escaping @Sendable (Call) -> SSHResult) { self.handler = handler }

    var calls: [Call] { state.withLock { $0.calls } }

    func setDelay(_ delay: Duration) { state.withLock { $0.delay = delay } }

    func run(_ arguments: [String], executable: URL, timeout: TimeInterval, limit: Int) async throws -> SSHResult {
        let call = Call(executable: executable.lastPathComponent, arguments: arguments)
        let delay = state.withLock { state -> Duration in
            state.calls.append(call)
            return state.delay
        }
        if delay != .zero { try await Task.sleep(for: delay) }
        return handler(call)
    }
}

let goodProbe = "HEKA-LOGIN 3\nHEKA-HOME=/home/dev\nHEKA-SYSTEM=Linux\nHEKA-GIT=1\nHEKA-TMUX=/usr/bin/tmux\n"

func result(_ status: Int32?, _ output: String = "", message: String = "") -> SSHResult {
    SSHResult(status: status, output: Data(output.utf8), message: message)
}
