#if os(macOS)
import SwiftUI

struct WorkspaceStrip: View {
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
        .sheet(isPresented: $isCreating) { LocalWorkspaceEditor() }
    }
}
#endif
