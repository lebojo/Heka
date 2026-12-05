import SwiftUI

struct EnvironmentVariablesField: View {
    @Binding var drafts: [EnvironmentVariableDraft]

    private var hasInvalidName: Bool { drafts.contains { !$0.isValid } }
    private var hasDuplicate: Bool { EnvironmentVariableDraft.hasDuplicateNames(drafts) }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text("Environment variables").font(Font.label)
            ForEach($drafts) { $draft in
                HStack(spacing: Spacing.s) {
                    TextField("NAME", text: $draft.name)
                        .font(.code).autocorrectionDisabled()
                    TextField("value", text: $draft.value)
                        .font(.code).autocorrectionDisabled()
                    Button { drafts.removeAll { $0.id == draft.id } } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove Variable")
                    .help("Remove Variable")
                }
                .textFieldStyle(.roundedBorder)
            }
            Button("Add Variable") { drafts.append(EnvironmentVariableDraft()) }
            if hasInvalidName {
                Text("A name uses letters, digits and underscores, and doesn’t start with a digit.")
                    .font(.caption).foregroundStyle(Color.danger)
            } else if hasDuplicate {
                Text("Two variables have the same name.")
                    .font(.caption).foregroundStyle(Color.danger)
            }
            Text("Stored in plain text — don’t put secrets here. Applied when the environment restarts.")
                .font(.caption).foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
