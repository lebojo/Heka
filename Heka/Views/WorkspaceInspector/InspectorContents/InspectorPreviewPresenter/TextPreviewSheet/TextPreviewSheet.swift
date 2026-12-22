import SwiftUI

struct TextPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPaneEmbedded) private var isPaneEmbedded

    @State private var lines: [TextPreviewLine]

    let preview: TextPreview
    let source: any InspectorSource

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(preview.title).font(.headline).lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if source.canOpenLocalFiles, let url = preview.url {
                    Button("Open") { source.openLocalFile(url) }
                }
                if !isPaneEmbedded { Button("Close") { dismiss() }.keyboardShortcut(.cancelAction) }
            }.padding()
            Divider()
            TextPreviewLines(lines: lines)
        }.previewSheetFrame(.text)
    }

    init(preview: TextPreview, source: any InspectorSource) {
        self.preview = preview
        self.source = source
        _lines = State(initialValue: preview.lines)
    }
}
