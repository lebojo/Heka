import Foundation

enum RuntimeRelaunch: Equatable, Sendable {
    case unavailable
    case pending(ConversationAgent)
    case ready(AgentResume, directory: String)
    case relaunching(ConversationAgent)

    init(process: AgentProcess?, options: AgentOptions, isNative: Bool, hasExited: Bool, returnsToShell: Bool = true,
         relaunching: ConversationAgent? = nil) {
        if let relaunching {
            self = .relaunching(relaunching)
            return
        }
        guard let process, !isNative, !hasExited, returnsToShell else {
            self = .unavailable
            return
        }
        guard var resume = process.resume else {
            self = .pending(process.agent)
            return
        }
        resume.isNative = true
        if process.agent == .claude {
            resume.model = options.model == .automatic ? nil : options.model.rawValue
            resume.effort = options.effort == .automatic ? nil : options.effort.rawValue
        }
        self = .ready(resume, directory: process.directory)
    }

    var agent: ConversationAgent? {
        switch self {
        case .unavailable: nil
        case .pending(let agent), .relaunching(let agent): agent
        case .ready(let resume, _): resume.agent
        }
    }

    var isReady: Bool {
        if case .ready = self { return true }
        return false
    }

    var isRelaunching: Bool {
        if case .relaunching = self { return true }
        return false
    }
}
