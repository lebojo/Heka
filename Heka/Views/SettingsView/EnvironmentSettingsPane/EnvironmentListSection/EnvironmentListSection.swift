import SwiftUI

struct EnvironmentListSection: View {
    @Environment(EnvironmentStore.self) private var store

    var body: some View {
        Section {
            if let loadError = store.loadError {
                ErrorMessage(text: loadError)
                Button("Try Again") { store.retryLoading() }
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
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
            Text("Each environment keeps its home folder on this Mac. Quitting Heka stops the running environments.")
                .font(.caption).foregroundStyle(Color.textSecondary)
        }
    }
}
