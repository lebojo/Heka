#if os(macOS)
import SwiftUI

struct CodeEditorHost: View {
    @State private var current: TextPreview
    @State private var location: EditorDestination?
    @State private var trail = EditorTrail<EditorDestination>()
    @State private var loading: String?
    @State private var failure: String?

    let root: String?
    let source: any InspectorSource

    private var navigation: EditorNavigation {
        EditorNavigation(canGoBack: trail.canGoBack, open: { open($0, from: $1) }, back: goBack)
    }

    var body: some View {
        CodeEditorSheet(preview: current, root: root, source: source, location: location, edits: nil, navigation: navigation)
            .id(current.id)
            .overlay {
                if let loading {
                    ProgressView("Opening \(loading)…").padding(Spacing.xxl).background(.regularMaterial, in: .rect(cornerRadius: Radius.m))
                }
            }
            .alert("Couldn’t Open the File", isPresented: $failure.isPresent) {
                Button("OK") { failure = nil }
            } message: { Text(failure ?? "") }
    }

    init(preview: TextPreview, root: String?, source: any InspectorSource) {
        _current = State(initialValue: preview)
        self.root = root
        self.source = source
    }

    private func open(_ destination: EditorDestination, from origin: EditorDestination) {
        guard loading == nil else { return }
        trail.willOpen(from: origin)
        load(destination)
    }

    private func goBack() {
        guard loading == nil, let stop = trail.willReturn() else { return }
        load(stop)
    }

    private func load(_ destination: EditorDestination) {
        loading = destination.url.lastPathComponent
        Task {
            defer { loading = nil }
            do {
                let content = try await source.editableTextContent(destination.url)
                current = TextPreview(title: destination.url.lastPathComponent, content: content, url: destination.url)
                location = destination
                trail.didChange()
            } catch {
                failure = String(localized: "“\(destination.url.lastPathComponent)” couldn’t be opened: \(error.localizedDescription)")
            }
        }
    }
}
#endif
