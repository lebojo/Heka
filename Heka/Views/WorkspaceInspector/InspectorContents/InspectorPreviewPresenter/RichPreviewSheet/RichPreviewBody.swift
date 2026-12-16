import SwiftUI

struct RichPreviewBody: View {
    @Binding var zoom: RichImageZoom
    @Binding var dimensions: String?

    let preview: RichFilePreview
    let revision: Int
    let source: any InspectorSource

    var body: some View {
        Group {
            switch preview.kind {
            case .image: RichImageView(zoom: $zoom, dimensions: $dimensions, url: preview.url, revision: revision)
            case .audio, .video: RichMediaPlayer(url: preview.url, revision: revision)
            #if os(macOS)
            case .pdf: RichPDFPreview(url: preview.url, revision: revision)
            case .document: RichQuickLookView(url: preview.url, revision: revision)
            #else
            case .pdf, .document: RichPreviewNotice(title: "Open This File on the Mac", message: "Open this file on the Mac to preview it.",
                                                    symbol: preview.kind.symbol, url: nil, source: source)
            #endif
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: "\(preview.kind.accessibilityName): \(preview.title)"))
    }
}
