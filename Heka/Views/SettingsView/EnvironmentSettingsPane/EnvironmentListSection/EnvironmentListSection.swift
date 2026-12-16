import SwiftUI

struct EnvironmentListSection: View {
    @Environment(EnvironmentStore.self) private var store

    var body: some View {
        Section {
            if !store.environments.contains(where: \.isContainer) {
                Text("A container environment is like another computer: a Linux container with its own projects, tools, agents and sign-ins.")
                    .foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(store.environments.filter(\.isContainer)) { environment in
                EnvironmentRow(environment: environment)
            }
            NewEnvironmentButton()
        } header: {
            Text("Container Environments")
        } footer: {
            Text("A container keeps its home folder on this Mac. Quitting Heka stops the running containers and disconnects SSH hosts; their tmux sessions keep running on the host.")
                .font(.caption).foregroundStyle(Color.textSecondary)
        }
    }
}
