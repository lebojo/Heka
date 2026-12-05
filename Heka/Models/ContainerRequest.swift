import Foundation

struct ContainerRequest: Decodable, Sendable {
    var version: Int?
    var argv: [String]
    var directory: String?
    var terminalID: String?
    var projectID: String?
    var worktreeID: String?
    var stdin: String?

    enum Outcome: Sendable {
        case output(String, exitCode: Int32)
        case request(BridgeRequest)
    }

    func outcome(id: UUID, scope: BridgeScope) -> Outcome {
        if AgentCLI.isHelp(argv) { return .output(AgentCLI.help + "\n", exitCode: 0) }
        do {
            var request = try AgentCLI.parse(argv, environment: environment, currentDirectory: directory)
            request.id = id
            request.callerProcessID = nil
            request.directory = scope.hostDirectory(forContainer: directory)
            if request.action == "terminal.send", request.text == nil, AgentCLI.readsStandardInput(argv) {
                request.text = AgentCLI.withoutFinalLineBreak(stdin ?? "")
            }
            if request.action == "project.add", let path = request.path { request.path = try scope.projectPath(path) }
            return .request(request)
        } catch {
            return .output(AgentCLI.failureOutput(error.localizedDescription) + "\n", exitCode: 1)
        }
    }

    private var environment: [String: String] {
        var variables: [String: String] = [:]
        if let projectID { variables["HEKA_PROJECT_ID"] = projectID }
        if let worktreeID { variables["HEKA_WORKTREE_ID"] = worktreeID }
        if let terminalID { variables["HEKA_TERMINAL_ID"] = terminalID }
        return variables
    }
}
