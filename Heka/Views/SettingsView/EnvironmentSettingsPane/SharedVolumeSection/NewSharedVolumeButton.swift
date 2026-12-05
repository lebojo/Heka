import SwiftUI

struct NewSharedVolumeButton: View {
    @Environment(EnvironmentStore.self) private var store

    @State private var isPresented = false

    var body: some View {
        Button("New Shared Volume…") { isPresented = true }
            .disabled(store.isReadOnly)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .sheet(isPresented: $isPresented) { SharedVolumeEditor(volume: nil) }
    }
}
