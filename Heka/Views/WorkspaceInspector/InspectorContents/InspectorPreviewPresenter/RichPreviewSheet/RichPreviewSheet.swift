import SwiftUI

struct RichPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var zoom = RichImageZoom.fit
    @State private var stamp: RichFilePreview.Stamp?
    @State private var revision = 0
    @State private var dimensions: String?

    let preview: RichFilePreview
    let root: String?
    let source: any InspectorSource

    private var summary: String {
        [dimensions, stamp?.byteCount.formatted(.byteCount(style: .file))].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        VStack(spacing: 0) {
            RichPreviewHeader(zoom: $zoom, preview: preview, summary: summary, source: source)
            Divider()
            RichPreviewContent(zoom: $zoom, dimensions: $dimensions, preview: preview, stamp: stamp, revision: revision, source: source)
        }
        .previewSheetFrame(.rich)
        .task(id: preview.id) { await watch() }
    }

    init(preview: RichFilePreview, root: String?, source: any InspectorSource) {
        self.preview = preview
        self.root = root
        self.source = source
        _stamp = State(initialValue: preview.stamp)
    }

    private func watch() async {
        #if os(macOS)
        guard source.canOpenLocalFiles, let root, !FilePane.path(of: preview.url, in: root).hasPrefix("/") else { return }
        for await _ in RepositoryFeed.shared.changes(at: root, source: source) {
            let latest = await RichPreviewService.stamp(of: preview.url)
            guard latest != stamp else { continue }
            stamp = latest
            if latest != nil { revision += 1 }
        }
        #endif
    }
}
