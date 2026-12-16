import SwiftUI

struct InspectorPreviewPresenter: ViewModifier {
    @Bindable var previews: InspectorPreviews

    let root: String?
    let source: any InspectorSource

    func body(content: Content) -> some View {
        content
            .task(id: previews.request) {
                await source.load(previews)
            }
            .task(id: previews.diffRoot) {
                guard let root = previews.diffRoot else { return }
                for await _ in RepositoryFeed.shared.changes(at: root, source: source) {
                    await previews.refreshDiff(readFile: { try await source.textContent($0) }, readDiff: { try await source.diff($0, in: $1, at: $2) })
                }
            }
            .sheet(item: $previews.current) { preview in
                switch preview {
                case .file(let file):
                    #if os(macOS)
                    if source.canEditFiles { CodeEditorHost(preview: file, root: root, source: source) } else { TextPreviewSheet(preview: file, source: source) }
                    #else
                    TextPreviewSheet(preview: file, source: source)
                    #endif
                case .markdown(let file): MarkdownPreviewSheet(preview: file, root: root, source: source)
                case .rich(let file): RichPreviewSheet(preview: file, root: root, source: source)
                case .diff(let diff): DiffPreviewSheet(preview: diff, source: source)
                }
            }
            .alert("Preview Unavailable", isPresented: $previews.error.isPresent) {
                Button("OK") { previews.error = nil }
            } message: { Text(previews.error ?? "") }
    }
}
