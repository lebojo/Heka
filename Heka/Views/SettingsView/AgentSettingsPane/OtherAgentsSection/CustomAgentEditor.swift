import SwiftUI

struct CustomAgentEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(SettingsStore.self) private var settings

    @State private var form: CustomAgentForm

    private var failure: String? {
        do { _ = try form.definition(among: settings.customAgents) }
        catch { return error.localizedDescription }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            Label("Custom Agent", systemImage: "terminal").font(.sheetTitle)
            Form {
                TextField("Name", text: $form.name, prompt: Text("My Agent"))
                TextField("Command", text: $form.command, prompt: Text(verbatim: "my-agent --verbose"))
                TextField("Command to resume (optional)", text: $form.resumeCommand, prompt: Text(verbatim: "my-agent --continue"))
                TextField("Command with a prompt (optional)", text: $form.promptCommand, prompt: Text(verbatim: "my-agent {prompt}"))
            }
            .font(.code)
            Text("Heka recognizes the agent by the first word of the command while it runs in a terminal. The command with a prompt lets you pick it as the default agent: {prompt} stands for the prompt, passed as a single argument.")
                .font(.callout).foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(Color.textSecondary)
            }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save", action: save).keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(failure != nil)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(Spacing.xxl)
        .frame(width: Dimension.ReviewFixSheet.width)
    }

    init(form: CustomAgentForm) {
        _form = State(initialValue: form)
    }

    private func save() {
        guard let definition = try? form.definition(among: settings.customAgents) else { return }
        if let index = settings.customAgents.firstIndex(where: { $0.id == definition.id }) { settings.customAgents[index] = definition }
        else { settings.customAgents.append(definition) }
        if settings.agentLaunch.generic?.id == definition.id { settings.agentLaunch.generic = definition.acceptsPrompt ? definition : nil }
        dismiss()
    }
}
