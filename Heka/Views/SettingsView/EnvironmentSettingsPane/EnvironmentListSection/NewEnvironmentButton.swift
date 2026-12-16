import SwiftUI

struct NewEnvironmentButton: View {
    @Environment(EnvironmentStore.self) private var store

    @State private var isPresented = false

    var body: some View {
        Button("New Container Environment…") { isPresented = true }
            .disabled(store.availability?.isReady != true || store.isReadOnly)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .sheet(isPresented: $isPresented) { EnvironmentEditor() }
    }
}
