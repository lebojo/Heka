import SwiftUI

struct RemoteImagesBar: View {
    let load: () -> Void

    var body: some View {
        HStack(spacing: Spacing.l) {
            Label("This document links to images on the web. They aren’t loaded so no server is contacted.", systemImage: "network.slash")
                .font(.caption).foregroundStyle(Color.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Load Remote Images", action: load)
        }
        .padding(.horizontal, Spacing.xl).padding(.vertical, Spacing.m)
        .background(.bar)
    }
}
