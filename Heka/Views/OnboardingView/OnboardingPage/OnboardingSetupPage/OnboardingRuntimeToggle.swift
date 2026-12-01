import SwiftUI

struct OnboardingRuntimeToggle: View {
    @Environment(SettingsStore.self) private var settings

    let agent: ConversationAgent

    var body: some View {
        Toggle(isOn: Bindable(settings).agentLaunch[nativeRuntime: agent]) {
            Text(agent.title)
            Text("Chat runs \(agent.title) inside Heka and shows its tools and approvals.")
        }
    }
}
