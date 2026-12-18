import SwiftUI

struct OnboardingPreferencesPage: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            OnboardingPageHeader(title: "Your Preferences", subtitle: "Two choices worth making now. You can change both later in Settings.")
            Form {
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
                OnboardingScrollbackSection()
            }
            .formStyle(.grouped)
        }
    }
}
