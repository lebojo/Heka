import SwiftUI

struct OtherAgentsSection: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(InstalledAgents.self) private var installedAgents

    @State private var form: CustomAgentForm?

    private var installedNames: [String] {
        installedAgents.generic.map(\.name)
    }

    var body: some View {
        Section {
            LabeledContent("Installed in the current workspace") {
                Text(installedNames.isEmpty ? String(localized: "None found") : installedNames.formatted(.list(type: .and)))
                    .foregroundStyle(Color.textSecondary).multilineTextAlignment(.trailing)
            }
            if let stopped = installedAgents.stoppedEnvironment {
                Label("“\(stopped)” is stopped, so Heka can’t look for the agents installed in it. Start it, then choose Look Again.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Color.textSecondary)
            }
            if let failure = installedAgents.lookupFailure {
                Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(Color.textSecondary)
            }
            Button("Look Again") { Task { await installedAgents.reload() } }
            ForEach(settings.customAgents) { agent in
                CustomAgentRow(agent: agent, edit: { form = CustomAgentForm(editing: agent) })
            }
            Button("Add a Custom Agent…") { form = CustomAgentForm() }
        } header: {
            Text("Other Agents")
        } footer: {
            Text("Heka recognizes about thirty other coding agents in your terminals: it names the terminal after them and shows their status. Chat stays on the terminal output for them. Add your own command below to recognize any other CLI agent.")
                .font(.caption).foregroundStyle(Color.textSecondary)
        }
        .sheet(item: $form) { form in
            CustomAgentEditor(form: form)
        }
    }
}

extension CustomAgentForm: Identifiable {}
