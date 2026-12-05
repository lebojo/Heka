import SwiftUI

struct SharedVolumeAccessList: View {
    @Environment(EnvironmentStore.self) private var store

    @Binding var access: [UUID: SharedVolumeAccess]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(spacing: Spacing.s) {
                Text("Access").font(Font.label)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Menu("All environments") {
                    Button("None") { setAll(nil) }
                    Button("Read Only") { setAll(.readOnly) }
                    Button("Read & Write") { setAll(.readWrite) }
                }
                .fixedSize()
            }
            ForEach(store.allEnvironments) { environment in
                SharedVolumeAccessRow(access: $access[environment.id], environment: environment)
            }
            Text("This Mac can always open the folder. “Shown” only lists the volume for This Mac in Heka.")
                .font(.caption).foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func setAll(_ choice: SharedVolumeAccess?) {
        for environment in store.allEnvironments {
            access[environment.id] = environment.isMain && choice != nil ? .readWrite : choice
        }
    }
}
