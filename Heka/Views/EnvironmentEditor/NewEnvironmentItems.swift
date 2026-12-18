import SwiftUI

struct NewEnvironmentItems: View {
    @Environment(EnvironmentStore.self) private var store

    @Binding var creating: NewEnvironmentKind?

    var body: some View {
        Button("New Workspace…", systemImage: "plus") { creating = .workspace }
            .disabled(!store.canCreateWorkspace)
        if store.offers(.container) {
            Button("New Container Environment…", systemImage: "shippingbox") { creating = .container }
                .disabled(!store.canCreateEnvironment)
        }
        if store.offers(.ssh) {
            Button("New SSH Host…", systemImage: "server.rack") { creating = .ssh }
                .disabled(store.isReadOnly)
        }
    }
}
