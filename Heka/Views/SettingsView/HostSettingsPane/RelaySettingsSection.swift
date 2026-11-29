import SwiftUI

struct RelaySettingsSection: View {
    @Environment(LocalHost.self) private var host

    @State private var server = ""
    @State private var password = ""
    @State private var error: String?
    @State private var isSaving = false

    private var hasChanges: Bool {
        server.trimmingCharacters(in: .whitespacesAndNewlines) != host.relayServer
            || password.trimmingCharacters(in: .whitespacesAndNewlines) != host.relayPassword
    }

    var body: some View {
        Section {
            TextField("Relay Address", text: $server, prompt: Text(verbatim: "relay.example.com:7443"))
                .textContentType(.URL)
                .autocorrectionDisabled()
            SecureField("Relay Password", text: $password)
            HStack {
                Button("Save Relay") { save() }
                    .disabled(isSaving || !hasChanges || server.isEmpty || password.isEmpty)
                if !host.relayServer.isEmpty {
                    Button("Remove Relay", role: .destructive) { remove() }
                        .disabled(isSaving)
                }
            }
            if host.relayAccess != nil {
                Text(host.enabled ? host.relay.status : String(localized: "Turn on Allow Access from the Local Network to use the relay."))
                    .foregroundStyle(Color.textSecondary)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(Color.danger)
            }
        } header: { Text("Access from Anywhere") } footer: {
            Text("Install heka-relay on a server, then enter the address and password it shows. The relay only forwards traffic that stays encrypted with the pairing code. After a change, scan the QR code again on your devices.")
        }
        .onAppear(perform: reset)
        .onChange(of: host.relayServer, reset)
        .onChange(of: host.relayPassword, reset)
    }

    private func reset() {
        server = host.relayServer
        password = host.relayPassword
    }

    private func save() {
        run { try await host.configureRelay(server: server, password: password) }
    }

    private func remove() {
        run { try await host.removeRelay() }
    }

    private func run(_ operation: @escaping () async throws -> Void) {
        isSaving = true
        error = nil
        Task {
            do { try await operation() } catch { self.error = error.localizedDescription }
            isSaving = false
        }
    }
}
