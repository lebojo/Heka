import SwiftUI

struct EnvironmentListSection: View {
    @Environment(EnvironmentStore.self) private var store

    var body: some View {
        Section {
            if let loadError = store.loadError {
                Text(loadError)
                    .font(.callout).foregroundStyle(Color.danger)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Try Again") { store.retryLoading() }
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            if store.environments.isEmpty {
                Text("An environment is like another computer: a Linux container with its own projects, tools, agents and sign-ins.")
                    .foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(store.environments) { environment in
                EnvironmentRow(environment: environment)
            }
            NewEnvironmentButton()
        } header: {
            Text("Environments")
        } footer: {
            Text("Each environment keeps its home folder on this Mac. Quitting Heka stops the running environments.")
                .font(.caption).foregroundStyle(Color.textSecondary)
        }
    }
}
