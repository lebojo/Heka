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
        relaunch.agent.flatMap { settings.agentLaunch.usesNativeRuntime(for: $0) && AgentRuntimes.supports($0, in: session.environmentID) ? $0 : nil }
    }

    var body: some View {
        VStack(spacing: 0) {
            if displayMode == .chat, session.hasChatAgent {
                LocalSessionChat(session: session)
                    .simultaneousGesture(TapGesture().onEnded { focus() })
                    .overlay(alignment: .topTrailing) { RemoteGridBadge(session: session) }
                if let relaunchableAgent {
                    RuntimeRelaunchBar(agent: relaunchableAgent, relaunch: relaunch, isBusy: !(session.agentStatus?.acceptsCommands ?? true)) {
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

    private func launch(_ agent: ConversationAgent) {
        focus()
        Task {
            do { try await session.launch(agent, skippingPermissions: settings.agentLaunch.skipsPermissions, from: .local) }
            catch { launchError = error.localizedDescription }
        }
    }
}
