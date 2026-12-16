import SwiftUI

struct CoordinationChildrenSection: View {
    @Environment(WorkspaceStore.self) private var store

    let children: [UUID]

    var body: some View {
        if !children.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Text("Started terminals").font(Font.sectionTitle)
                ForEach(children, id: \.self) { child in
                    Label(store.context(for: child)?.terminal.name ?? String(localized: "Closed terminal"), systemImage: "terminal")
                        .font(Font.callout)
                }
            }
        }
    }
}
