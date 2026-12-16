#if os(macOS)
import SwiftUI

struct JiraSettingsSection: View {
    @Environment(SettingsStore.self) private var settings

    @State private var token = ""
    @State private var isSaved = false
    @State private var status = ConnectionStatus.idle
    @State private var operation: Task<Void, Never>?

    private var isTesting: Bool { status == .testing }
    private var isTokenBlank: Bool { token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        @Bindable var settings = settings
        Section {
            TextField("Site", text: $settings.tasks.jiraSite, prompt: Text("your-team.atlassian.net"))
                .autocorrectionDisabled()
            TextField("Email", text: $settings.tasks.jiraEmail, prompt: Text("you@example.com"))
                .autocorrectionDisabled()
            SecureField("API Token", text: $token, prompt: Text(isSaved ? "Saved in the Keychain" : "API Token"))
                .disabled(isTesting)
            HStack {
                Button("Save") { run { try await save() } }
                    .disabled(isTokenBlank || isTesting)
                Button("Remove") { run { try await remove() } }
                    .disabled(!isSaved || isTesting)
                Button(isTesting ? "Stop" : "Test Connection") {
                    if isTesting { operation?.cancel() } else { test() }
                }
                .disabled(token.isEmpty && !isSaved)
            }
            ConnectionStatusRow(status: status)
        } header: {
            Text("Jira Cloud")
        } footer: {
            Text("Create an API token in your Atlassian account under Security › API tokens. Heka keeps it in your Keychain and shows the issues assigned to you that aren’t done.")
                .font(.caption).foregroundStyle(Color.textSecondary)
        }
        .task { await load() }
        .onDisappear { operation?.cancel() }
    }

    private func load() async {
        do { isSaved = try await SecretStore.load(.jiraAPIToken) != nil }
        catch { status = .failed(WorkItemError.describe(error)) }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        operation = Task {
            do { try await work() }
            catch is CancellationError {}
            catch { status = .failed(WorkItemError.describe(error)) }
        }
    }

    private func save() async throws {
        try await SecretStore.save(token.trimmingCharacters(in: .whitespacesAndNewlines), for: .jiraAPIToken)
        token = ""
        isSaved = true
        status = .idle
        settings.tasks.credentialsRevision += 1
    }

    private func remove() async throws {
        try await SecretStore.delete(.jiraAPIToken)
        isSaved = false
        status = .idle
        settings.tasks.credentialsRevision += 1
    }

    private func test() {
        status = .testing
        let typed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let site = settings.tasks.jiraSite
        let email = settings.tasks.jiraEmail
        operation = Task {
            status = await ConnectionStatus.result {
                let secret = typed.isEmpty ? try await SecretStore.load(.jiraAPIToken) ?? "" : typed
                guard let account = JiraAccount(site: site, email: email, token: secret) else {
                    throw WorkItemError.failed(String(localized: "Enter the site address (for example your-team.atlassian.net), your email and an API token."))
                }
                return try await JiraClient.userName(account: account)
            }
        }
    }
}
#endif
