import SwiftUI

struct SharedVolumeSection: View {
    @Environment(EnvironmentStore.self) private var store

    var body: some View {
        Section {
            if store.sharedVolumes.isEmpty {
                Text("A shared volume is a folder that several environments can open, at \(SharedVolume.mountRoot)/<name>. It is the only way for environments to exchange files.")
                    .foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(store.sharedVolumes) { volume in
                SharedVolumeRow(volume: volume)
            }
            NewSharedVolumeButton()
        } header: {
            Text("Shared Volumes")
        } footer: {
            Text("This Mac sees a shared volume as a normal folder: Heka can’t make it read-only there.")
                .font(.caption).foregroundStyle(Color.textSecondary)
        }
    }
}
