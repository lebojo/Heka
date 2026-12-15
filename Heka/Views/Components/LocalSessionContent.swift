import SwiftUI

struct LocalSessionContent: View {
    @AppStorage("sessionDisplayMode") private var displayMode: SessionDisplayMode = .terminal

    @Environment(SettingsStore.self) private var settings
    @Environment(InstalledAgents.self) private var installedAgents

    @State private var launchError: String?

    let session: TerminalSession
    let isFocused: Bool
    let focus: () -> Void

    private var relaunch: RuntimeRelaunch { session.runtimeRelaunch }

    private var relaunchableAgent: ConversationAgent? {
        relaunch.agent.flatMap { AgentRuntimes.supports($0, in: session.environmentID) ? $0 : nil }
    }

    private var isBusy: Bool { !(session.agentStatus?.acceptsCommands ?? true) }

    private var sendWarning: TerminalSendWarning? {
        guard let agent = relaunchableAgent, !relaunch.isRelaunching else { return nil }
        let canSwitch = relaunch.isReady && !isBusy
        if let skipped = session.skippedSendWarningWithSwitch, skipped || !canSwitch { return nil }
        let session = session
        return TerminalSendWarning(agent: agent, enablesRuntime: !settings.agentLaunch.usesNativeRuntime(for: agent),
                                   canSwitch: canSwitch, isBusy: isBusy,
                                   switchToRuntime: { switchToRuntime(agent) },
                                   sendAnyway: { session.skippedSendWarningWithSwitch = canSwitch })
    }

    var body: some View {
        VStack(spacing: 0) {
            if displayMode == .chat, session.hasChatAgent {
                LocalSessionChat(session: session)
                    .environment(\.terminalSendWarning, sendWarning)
                    .simultaneousGesture(TapGesture().onEnded { focus() })
                    .overlay(alignment: .topTrailing) { RemoteGridBadge(session: session) }
                if let relaunchableAgent {
                    RuntimeRelaunchBar(agent: relaunchableAgent, relaunch: relaunch, isBusy: isBusy,
                                       isRuntimeEnabled: settings.agentLaunch.usesNativeRuntime(for: relaunchableAgent)) {
                        relaunchWithRuntime()
                    }
                }
            } else {
                NativeTerminalView(session: session, appearance: settings.terminal, isFocused: isFocused) { focus() }
                    .id(ObjectIdentifier(session))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .topTrailing) { RemoteGridBadge(session: session) }
                    .task(id: session.native?.isLive) { await attachNativeTerminal() }
                if let native = session.native, !session.attachesNativeTerminal, !session.hasExited {
                    RuntimeSessionBar(agent: native.agent, isBusy: native.turn.isBusy) { continueInTerminal() }
                }
                if displayMode == .chat, !session.hasExited, !installedAgents.agents.isEmpty {
                    AgentShortcutBar(agents: installedAgents.agents) { agent in launch(agent) }
                        .disabled(session.isLaunchingAgent)
                }
            }
        }
        .onChange(of: session.nativeExitNotice, initial: true) { showNativeExit() }
        .alert("Couldn’t Complete the Operation", isPresented: $launchError.isPresent) {
            Button("OK") { launchError = nil }
        } message: { Text(launchError ?? "") }
    }

    private func showNativeExit() {
        guard let notice = session.nativeExitNotice else { return }
        launchError = notice
        session.dismissNativeExitNotice()
    }

    private func attachNativeTerminal() async {
        do { try await session.attachNativeTerminal() }
        catch { launchError = error.localizedDescription }
    }

    private func continueInTerminal() {
        focus()
        Task {
            do { try await session.continueInTerminal() }
            catch { launchError = error.localizedDescription }
        }
    }

    private func relaunchWithRuntime() {
        focus()
        Task {
            do { try await session.relaunchWithRuntime() }
            catch { launchError = error.localizedDescription }
        }
    }

    private func switchToRuntime(_ agent: ConversationAgent) {
        settings.agentLaunch[nativeRuntime: agent] = true
        relaunchWithRuntime()
    }

    private func launch(_ agent: ConversationAgent) {
        focus()
        Task {
            do { try await session.launch(agent, skippingPermissions: settings.agentLaunch.skipsPermissions, from: .local) }
            catch { launchError = error.localizedDescription }
        }
    }
}
