import Foundation
import Observation

@MainActor final class WorkspaceAutomationLauncher: AutomationLaunching {
    nonisolated static let nativeStartTimeout: Duration = .seconds(90)
    nonisolated static let closedTerminalCheck: Duration = .seconds(30)

    private let store: WorkspaceStore
    private let settings: SettingsStore
    private let environments: EnvironmentStore
    private let installedAgents: InstalledAgents

    init(store: WorkspaceStore, settings: SettingsStore, environments: EnvironmentStore, installedAgents: InstalledAgents) {
        self.store = store
        self.settings = settings
        self.environments = environments
        self.installedAgents = installedAgents
    }

    func blocker(for automation: Automation) -> AutomationBlocker? {
        guard let project = store.projects.first(where: { $0.id == automation.projectID }) else {
            return .broken(String(localized: "The project of this automation was removed from Heka. Edit the automation to choose another project."))
        }
        if store.isReadOnly {
            return .paused(String(localized: "The saved organization is unreadable, so Heka can’t open terminals. Fix it, then use Retry in the app."))
        }
        let name = environments.environment(project.environment)?.name ?? ""
        switch environments.state(of: project.environment) {
        case .running: break
        case .missing:
            return .broken(String(localized: "The environment of this project no longer exists. Edit the automation to choose another project."))
        case .stopped, .starting, .stopping, .unavailable:
            if !automation.startsEnvironment {
                return .paused(String(localized: "The environment “\(name)” isn’t running. Start it, or let this automation start it, so the automation can run."))
            }
        }
        let installed = installedAgents.agents
        if project.environment == HekaEnvironment.mainID, !installed.isEmpty, !installed.contains(automation.agent) {
            return .broken(String(localized: "\(automation.agent.title) isn’t installed on this Mac. Install it, or edit the automation to use another agent."))
        }
        return nil
    }

    func repository(of automation: Automation) -> String? {
        store.projects.first { $0.id == automation.projectID }?.path
    }

    func launch(_ automation: Automation, prompt: String, branch: String?) async throws -> AutomationLaunch {
        guard let project = store.projects.first(where: { $0.id == automation.projectID }) else {
            throw AutomationLaunchError(message: String(localized: "The project of this automation was removed from Heka. Edit the automation to choose another project."))
        }
        if project.environment != HekaEnvironment.mainID {
            guard automation.startsEnvironment || environments.state(of: project.environment) == .running else {
                throw AutomationLaunchError(message: String(localized: "The environment of this project isn’t running. Start it, then run the automation again."))
            }
            do { try await GitInvoker.prepare(at: project.path) }
            catch { throw AutomationLaunchError(message: String(localized: "Couldn’t start the environment: \(error.localizedDescription)")) }
        }
        let agent = automation.agent
        let skipsPermissions = automation.skipsPermissions && settings.agentLaunch.skipsPermissions
        let runtime = nativeRuntime(for: agent, in: project)
        let command = runtime == nil ? agent.promptCommand(prompt, skippingPermissions: skipsPermissions) : []
        let context: TerminalContext
        do {
            if let branch {
                context = try await store.createWorktree(projectID: project.id, branch: branch, command: command, select: false)
                store.rename(context.terminal.id, to: automation.name)
            } else {
                guard let worktree = project.worktrees.first(where: \.isPrimary) ?? project.worktrees.first else {
                    throw AutomationLaunchError(message: String(localized: "This project has no folder to open a terminal in."))
                }
                context = try store.addTerminal(projectID: project.id, worktreeID: worktree.id, name: automation.name, command: command, select: false)
            }
        } catch let error as AutomationLaunchError {
            throw error
        } catch {
            throw AutomationLaunchError(message: String(localized: "Couldn’t create the worktree or the terminal: \(error.localizedDescription)"))
        }
        let launch = AutomationLaunch(projectID: context.project.id, worktreeID: context.worktree.id, terminalID: context.terminal.id, branch: branch)
        guard let runtime else { return launch }
        guard let session = store.sessions.session(context.terminal.id) else {
            throw AutomationLaunchError(message: String(localized: "The terminal closed before the agent started."), launch: launch)
        }
        do {
            try await Self.start(session, runtime: runtime, agent: agent, prompt: prompt, skipsPermissions: skipsPermissions, automation: automation)
        } catch {
            throw AutomationLaunchError(message: String(localized: "\(agent.title) didn’t start: \(error.localizedDescription) Open its terminal to see the details."), launch: launch)
        }
        return launch
    }

    func ending(of launch: AutomationLaunch) async -> AutomationEnding {
        var sawWorking = false
        while true {
            guard store.context(for: launch.terminalID) != nil, let session = store.sessions.session(launch.terminalID) else { return .finished }
            if let native = session.native {
                if !native.isLive && native.isStarted {
                    return .failed(String(localized: "The agent stopped before finishing. Open its terminal to see where it stopped."))
                }
                if case .finished(let outcome, let error) = native.transcript.wait {
                    if let error { return .failed(error) }
                    return outcome == .failed ? .failed(String(localized: "The agent ended its turn with an error. Open its terminal to see why.")) : .finished
                }
            } else if session.hasExited {
                guard let code = session.exitCode, code != 0 else { return .finished }
                return .failed(String(localized: "The agent exited with code \(code). Open its terminal to see why."))
            } else {
                let status = store.sessions.agentStatuses[launch.terminalID]
                sawWorking = sawWorking || status == .working
                if sawWorking, status == .ready { return .finished }
            }
            await Self.nextChange { _ = (session.hasExited, session.native?.transcript.wait, session.native?.isLive, self.store.sessions.agentStatuses[launch.terminalID]) }
        }
    }

    func wait(of launch: AutomationLaunch) -> AgentWait? {
        guard let session = store.sessions.session(launch.terminalID) else { return nil }
        if let native = session.native {
            guard case .awaitingApproval(let approval) = native.transcript.wait else { return nil }
            return AgentWait(request: approval.title)
        }
        return store.sessions.agentStatuses[launch.terminalID] == .waitingForInput ? AgentWait(request: nil) : nil
    }

    func waitChange(of launch: AutomationLaunch) async {
        guard let session = store.sessions.session(launch.terminalID) else {
            try? await Task.sleep(for: Self.closedTerminalCheck)
            return
        }
        await Self.nextChange { _ = (session.hasExited, session.native?.transcript.wait, self.store.sessions.agentStatuses[launch.terminalID]) }
    }

    func settledTurn(of launch: AutomationLaunch, ignoring approvalID: String?) async -> BotTurn {
        while true {
            guard store.context(for: launch.terminalID) != nil, let session = store.sessions.session(launch.terminalID) else { return .ended(failure: nil) }
            guard let native = session.native else {
                switch await ending(of: launch) {
                case .finished: return .ended(failure: nil)
                case .failed(let message): return .ended(failure: message)
                }
            }
            if !native.isLive && native.isStarted {
                return .ended(failure: String(localized: "The agent stopped before finishing. Open its terminal to see where it stopped."))
            }
            if let approvalID, !native.transcript.isPending(approvalID) { return .resumed }
            switch native.transcript.wait {
            case .awaitingApproval(let approval) where approval.id != approvalID:
                return .awaiting(approval)
            case .finished(let outcome, let error):
                let failure = error ?? (outcome == .failed ? String(localized: "The agent ended its turn with an error. Open its terminal to see why.")
                                        : outcome == .interrupted ? String(localized: "The turn was interrupted.") : nil)
                let tail = native.transcript.messages.reversed().prefix { $0.kind != .input }
                return .finished(reply: tail.first { $0.kind == .assistant }?.text,
                                 pullRequest: BotFormat.pullRequestLink(in: tail.filter { $0.kind == .assistant || $0.kind == .tool }.map(\.text).reversed()),
                                 failure: failure)
            default:
                break
            }
            await Self.nextChange { _ = (session.hasExited, session.native?.transcript.wait, session.native?.isLive) }
        }
    }

    func isConversational(_ launch: AutomationLaunch) -> Bool {
        store.sessions.session(launch.terminalID)?.native?.isLive == true
    }

    func send(_ text: String, to launch: AutomationLaunch) async throws {
        guard let native = store.sessions.session(launch.terminalID)?.native, native.isLive else {
            throw WorkspaceError(message: String(localized: "The agent’s session is closed."))
        }
        try await native.send(text)
    }

    func answer(_ response: AgentApprovalResponse, approvalID: String, to launch: AutomationLaunch) async throws {
        guard let session = store.sessions.session(launch.terminalID) else { throw WorkspaceError(message: String(localized: "The agent’s session is closed.")) }
        try await session.respond(to: approvalID, with: response)
    }

    private func nativeRuntime(for agent: ConversationAgent, in project: Project) -> (any AgentRuntime)? {
        guard project.environment == HekaEnvironment.mainID || AgentRuntimes.environmentAgents.contains(agent) else { return nil }
        return store.sessions.nativeRuntime(for: agent, in: project.environment)
    }

    private static func start(_ session: TerminalSession, runtime: any AgentRuntime, agent: ConversationAgent, prompt: String,
                              skipsPermissions: Bool, automation: Automation) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try await session.startNative(runtime, agent: agent, prompt: prompt, skippingPermissions: skipsPermissions,
                                              model: automation.model, effort: automation.effort, mode: automation.mode)
            }
            group.addTask {
                try await Task.sleep(for: nativeStartTimeout)
                throw WorkspaceError(message: String(localized: "It didn’t start within \(Int(nativeStartTimeout.components.seconds)) seconds."))
            }
            defer { group.cancelAll() }
            try await group.next()
        }
    }

    private static func nextChange(of read: @escaping @MainActor () -> Void) async {
        let (changes, signal) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        withObservationTracking { read() } onChange: { signal.yield() }
        let fallback = Task {
            try? await Task.sleep(for: closedTerminalCheck)
            signal.yield()
        }
        for await _ in changes { break }
        fallback.cancel()
    }
}
