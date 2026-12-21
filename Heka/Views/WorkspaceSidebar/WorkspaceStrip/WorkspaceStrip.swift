#if os(macOS)
import SwiftUI

struct WorkspaceStrip: View {
    @Environment(EnvironmentStore.self) private var environments

    @State private var isCreating = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            WorkspaceStripRow(isCreating: $isCreating)
            ScrollView(.horizontal, showsIndicators: false) {
                WorkspaceStripRow(isCreating: $isCreating)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.horizontal, Spacing.l).padding(.top, Spacing.m)
        .sheet(isPresented: $isCreating) { WorkspaceEditSheet(environmentID: environments.activeWorkspace.environmentID) }
    }
}
#endif
