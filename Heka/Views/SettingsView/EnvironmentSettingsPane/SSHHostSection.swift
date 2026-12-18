import SwiftUI

struct SSHHostSection: View {
    @Environment(EnvironmentStore.self) private var store

    @State private var creating: NewEnvironmentKind?

    var body: some View {
        Section {
            if !store.environments.contains(where: \.isSSH) {
                Text("An SSH host is a remote machine reached with your own SSH keys. Its terminals live in tmux on the host, so they survive a dropped connection. Projects, Git and files on the host aren’t supported yet.")
                    .foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(store.environments.filter(\.isSSH)) { environment in
                EnvironmentRow(environment: environment)
            }
            Button("New SSH Host…") { creating = .ssh }
                .disabled(!store.offers(.ssh) || store.isReadOnly)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .sheet(item: $creating) { NewEnvironmentSheet(kind: $0) }
        } header: {
            Text("SSH Hosts")
        } footer: {
            Text("SSH hosts only need the ssh tool that comes with macOS, so they work on every Mac. Quitting Heka disconnects them; their tmux sessions keep running on the host.")
                .font(.caption).foregroundStyle(Color.textSecondary)
        }
    }
}
