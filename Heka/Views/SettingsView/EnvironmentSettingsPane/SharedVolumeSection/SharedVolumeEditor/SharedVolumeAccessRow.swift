import SwiftUI

struct SharedVolumeAccessRow: View {
    @Binding var access: SharedVolumeAccess?

    let environment: HekaEnvironment

    var body: some View {
        Picker(selection: $access) {
            Text("None").tag(SharedVolumeAccess?.none)
            if environment.isMain {
                Text("Shown").tag(SharedVolumeAccess?.some(.readWrite))
            } else {
                Text("Read Only").tag(SharedVolumeAccess?.some(.readOnly))
                Text("Read & Write").tag(SharedVolumeAccess?.some(.readWrite))
            }
        } label: {
            Label(environment.name, systemImage: environment.displaySymbol.systemName)
                .foregroundStyle(environment.tint?.color ?? Color.textSecondary)
        }
        .fixedSize()
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
