import SwiftUI

struct RichPreviewHeader: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPaneEmbedded) private var isPaneEmbedded

    @Binding var zoom: RichImageZoom

    let preview: RichFilePreview
    let summary: String
    let source: any InspectorSource

    var body: some View {
        HStack(spacing: Spacing.l) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(preview.title).font(.headline).lineLimit(1).truncationMode(.middle)
                if !summary.isEmpty {
                    Text(summary).font(.caption).foregroundStyle(Color.textSecondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if preview.kind == .image {
                Button("Fit") { zoom = .fit }.disabled(zoom == .fit)
                Button("Actual Size") { zoom = .scaled(1) }.disabled(zoom == .scaled(1))
            }
            if source.canOpenLocalFiles {
                Button("Open") { source.openLocalFile(preview.url) }
            }
            if !isPaneEmbedded { Button("Close") { dismiss() }.keyboardShortcut(.cancelAction) }
        }.padding()
    }
}
