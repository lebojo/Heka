#if os(macOS)
import SwiftUI

struct LinearSettingsSection: View {
    @Environment(SettingsStore.self) private var settings

    @State private var key = ""
    @State private var isSaved = false
    @State private var status = ConnectionStatus.idle
    @State private var operation: Task<Void, Never>?

    private var isTesting: Bool { status == .testing }
    private var isKeyBlank: Bool { key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        Section {
            SecureField("API Key", text: $key, prompt: Text(isSaved ? "Saved in the Keychain" : "lin_api_…"))
                .disabled(isTesting)
            HStack {
                Button("Save") { run { try await save() } }
                    .disabled(isKeyBlank || isTesting)
                Button("Remove") { run { try await remove() } }
                    .disabled(!isSaved || isTesting)
                Button(isTesting ? "Stop" : "Test Connection") {
                    if isTesting { operation?.cancel() } else { test() }
                }
                .disabled(key.isEmpty && !isSaved)
            }
            ConnectionStatusRow(status: status)
        } header: {
            Text("Linear")
        } footer: {
            Text("Create a personal API key in Linear under Settings › Account › Security & access. Heka keeps it in your Keychain and shows the issues assigned to you that are started or not started.")
                .font(.caption).foregroundStyle(Color.textSecondary)
        }
        .task { await load() }
        .onDisappear { operation?.cancel() }
    }

    private func load() async {
        do { isSaved = try await SecretStore.load(.linearAPIKey) != nil }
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
        try await SecretStore.save(key.trimmingCharacters(in: .whitespacesAndNewlines), for: .linearAPIKey)
        key = ""
        isSaved = true
        status = .idle
        settings.tasks.credentialsRevision += 1
    }

    private func remove() async throws {
        try await SecretStore.delete(.linearAPIKey)
        isSaved = false
        status = .idle
        settings.tasks.credentialsRevision += 1
    }

    private func test() {
        status = .testing
        let typed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        operation = Task {
            status = await ConnectionStatus.result {
                guard let apiKey = typed.isEmpty ? try await SecretStore.load(.linearAPIKey) : typed, !apiKey.isEmpty else {
                    throw WorkItemError.notConfigured(.linear)
                }
                return try await LinearClient.viewerName(apiKey: apiKey)
            }
        }
    }
}
#endif
