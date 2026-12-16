import SwiftUI

struct NewEnvironmentItems: View {
    @Environment(EnvironmentStore.self) private var store

    @Binding var creating: NewEnvironmentKind?

    var body: some View {
        Button("Linux Container…") { creating = .container }
            .disabled(!store.canCreateEnvironment)
        Button("SSH Host…") { creating = .ssh }
            .disabled(store.isReadOnly)
    }
}
