import SwiftUI

struct NewEnvironmentButton: View {
    @Environment(EnvironmentStore.self) private var store

    @State private var creating: NewEnvironmentKind?

    var body: some View {
        Button("New Container Environment…") { creating = .container }
            .disabled(store.availability?.isReady != true || !store.canCreateEnvironment)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .sheet(item: $creating) { NewEnvironmentSheet(kind: $0) }
    }
}
