import SwiftUI

struct RichPreviewContent: View {
    @Binding var zoom: RichImageZoom
    @Binding var dimensions: String?

    let preview: RichFilePreview
    let stamp: RichFilePreview.Stamp?
    let revision: Int
    let source: any InspectorSource

    var body: some View {
        if !source.canOpenLocalFiles {
            RichPreviewNotice(title: "Open This File on the Mac", message: "Heka previews images, PDFs, audio and video on the Mac that holds the project. Open this file there.",
                              symbol: preview.kind.symbol, url: nil, source: source)
        } else if let stamp {
            if preview.kind.accepts(byteCount: stamp.byteCount) {
                RichPreviewBody(zoom: $zoom, dimensions: $dimensions, preview: preview, revision: revision, source: source)
            } else {
                RichPreviewNotice(title: "File Too Large to Preview",
                                  message: "This file is \(stamp.byteCount.formatted(.byteCount(style: .file))). Heka previews files of this kind up to \(preview.kind.formattedLimit).",
                                  symbol: "arrow.up.right.square", url: preview.url, source: source)
            }
        } else {
            RichPreviewNotice(title: "File Not Found", message: "This file was moved or deleted. The preview comes back if the file reappears.",
                              symbol: "questionmark.folder", url: nil, source: source)
        }
    }
}
