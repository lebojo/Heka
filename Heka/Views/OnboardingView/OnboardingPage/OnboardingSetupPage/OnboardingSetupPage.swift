import SwiftUI

struct OnboardingSetupPage: View {
    @Environment(InstalledAgents.self) private var installedAgents
    @Environment(EnvironmentStore.self) private var environments
    @Environment(EnvironmentController.self) private var environmentController

    @State private var check = OnboardingSetupCheck()
    @State private var components = OnboardingComponentsCheck()
    @State private var hasCheckedAgents = false

    private let gitHubURL = URL(string: "https://cli.github.com")!

    private var gitHubStatus: OnboardingCheckStatus {
        if check.installation == .running { return .working("Installing…") }
        switch check.gitHub {
        case .checking: return .checking
        case .missing: return check.installation.failure == nil ? .problem("Not installed") : .problem("Installation failed")
        case .signedOut: return .problem("Run gh auth login in a terminal")
        case .signedIn: return .ready("Signed in")
        }
    }

    private var containerStatus: OnboardingCheckStatus {
        if environmentController.serviceStart.isStarting { return .working("Starting…") }
        switch environments.availability {
        case .ready?: return .ready("Ready")
        case .cliMissing?: return .problem("Not installed")
        case .cliTooOld?: return .problem("Update required")
        case .serviceStopped?: return .problem("Service stopped")
        case .failed?: return .problem("Check failed")
        case .unsupportedHardware?, .unsupportedOS?, nil: return .checking
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            OnboardingPageHeader(title: "Setup Check", subtitle: "Some features rely on tools installed on your Mac. Nothing here is required to continue.")
            Form {
                Section("heka Command") {
                    ForEach(OnboardingComponent.allCases) { component in
                        OnboardingComponentRow(check: components, component: component)
                    }
                }
                Section("GitHub") {
                    OnboardingCheckRow(title: "GitHub CLI", status: gitHubStatus,
                                       accessory: OnboardingGitHubInstallActions(check: check, webURL: gitHubURL))
                    if let failure = check.installation.failure, check.gitHub == .missing {
                        Text(failure)
                            .font(.caption)
                            .foregroundStyle(Color.danger)
                            .lineLimit(4)
                            .textSelection(.enabled)
                    }
                }
                Section("Environments") {
                    Text("SSH hosts need nothing more than the ssh tool that comes with macOS. Containers are optional and need Apple’s container tool.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if environments.availability?.isFeatureVisible == true {
                        OnboardingCheckRow(title: "Containers", status: containerStatus, accessory: OnboardingContainerActions())
                        if let failure = environmentController.serviceStart.failure {
                            Text(failure)
                                .font(.caption)
                                .foregroundStyle(Color.danger)
                                .lineLimit(4)
                                .textSelection(.enabled)
                        }
                    }
                }
                Section("Agents") {
                    ForEach(ConversationAgent.allCases) { agent in
                        OnboardingCheckRow(title: LocalizedStringKey(agent.title), status: agentStatus(agent),
                                           accessory: OnboardingInstallLink(url: agentFixURL(agent)))
                    }
                }
                if !AgentRuntimes.supported.isEmpty {
                    Section {
                        ForEach(AgentRuntimes.supported) { agent in
                            OnboardingRuntimeToggle(agent: agent)
                        }
                    } header: {
                        Text("Native Runtime (Experimental)")
                    } footer: {
                        Text("Experimental: this may change between versions. Agents started by hand in Terminal keep working as before. You can change it later in Settings → Agents.")
                            .font(.caption)
                            .foregroundStyle(Color.textSecondary)
                    }
                }
            }
            .formStyle(.grouped)
        }
        .task { await check.refresh() }
        .task { await environmentController.refreshAvailability() }
        .task { await components.refresh() }
        .task(checkAgents)
    }

    private func checkAgents() async {
        await installedAgents.reload()
        hasCheckedAgents = true
    }

    private func agentStatus(_ agent: ConversationAgent) -> OnboardingCheckStatus {
        guard hasCheckedAgents else { return .checking }
        return installedAgents.agents.contains(agent) ? .ready("Installed") : .problem("Not installed")
    }

    private func agentFixURL(_ agent: ConversationAgent) -> URL? {
        hasCheckedAgents && !installedAgents.agents.contains(agent) ? agent.installURL : nil
    }
}
