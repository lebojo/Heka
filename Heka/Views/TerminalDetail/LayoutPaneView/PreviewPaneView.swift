import SwiftUI

struct PreviewPaneView: View {
    @Environment(\.workspaceVisible) private var workspaceVisible

    @State private var phase = PanePhase.loading
    @State private var reloadTask: Task<Void, Never>?
    @State private var trail = EditorTrail<EditorDestination>()
    @State private var location: EditorDestination?

    @Binding var preview: InspectorPreview?

    let paneID: UUID
    let store: WorkspaceStore
    let edits: PaneEditBuffers
    let focus: () -> Void
    let content: PaneContent
    let worktreePath: String
    let source: any InspectorSource

    private var paneEdits: PaneEdits { PaneEdits(buffers: edits, paneID: paneID, focus: focus) }
    private var navigation: EditorNavigation {
        EditorNavigation(canGoBack: trail.canGoBack, open: { open($0, from: $1) }, back: goBack)
    }

    var body: some View {
        Group {
            switch preview {
            case .file(let file):
                if source.canEditFiles {
                    CodeEditorSheet(preview: file, root: worktreePath, source: source, location: location, edits: paneEdits, navigation: navigation,
                                    isReadOnly: file.url.map { FilePane.path(of: $0, in: worktreePath).hasPrefix("/") } ?? true).id(file.id)
                } else {
                    TextPreviewSheet(preview: file, source: source)
                }
            case .markdown(let file): MarkdownPreviewSheet(preview: file, root: worktreePath, source: source, edits: paneEdits).id(file.id)
            case .rich(let file): RichPreviewSheet(preview: file, root: worktreePath, source: source).id(file.id)
            case .diff(let diff): DiffPreviewSheet(preview: diff, source: source)
            case nil: PaneUnavailableView(phase: phase, content: content) { reload() }
            }
        }
        .task(id: workspaceVisible) {
            guard workspaceVisible else { return }
            defer { reloadTask?.cancel() }
            for await _ in RepositoryFeed.shared.changes(at: worktreePath, source: source) { reload() }
        }
        .onChange(of: content) { _, new in
            if case .file(let pane) = new, pane.url(in: worktreePath).standardizedFileURL == location?.url.standardizedFileURL { trail.didChange() } else { trail.cancel() }
            preview = nil
            phase = .loading
            reload()
        }
        .onDisappear { reloadTask?.cancel() }
    }

    private func open(_ destination: EditorDestination, from origin: EditorDestination) {
        trail.willOpen(from: origin)
        location = destination
        store.requestOpenFile(FilePane.path(of: destination.url, in: worktreePath), inPane: paneID)
    }

    private func goBack() {
        guard let stop = trail.willReturn() else { return }
        location = stop
        store.requestOpenFile(FilePane.path(of: stop.url, in: worktreePath), inPane: paneID)
    }

    private func reload() {
        reloadTask?.cancel()
        reloadTask = Task { await performReload() }
    }

    private func performReload() async {
        do {
            let loaded = try await loadPreview()
            try Task.checkCancellation()
            apply(loaded)
        } catch is CancellationError { return }
        catch {
            if edits.isDirty(paneID), preview != nil { return }
            preview = nil
            phase = .failed(error.localizedDescription)
        }
    }

    private func apply(_ loaded: InspectorPreview?) {
        guard let loaded else {
            preview = nil
            phase = .empty
            return
        }
        phase = .shown
        if source.canEditFiles, case .file(let current) = preview, case .file(let new) = loaded, current.url == new.url { return }
        if case .rich(let current) = preview, case .rich(let new) = loaded, current.url == new.url { return }
        if case .markdown(let current) = preview, case .markdown(let new) = loaded,
           current.text == new.text || edits.isDirty(paneID) { return }
        preview = loaded
    }

    private func loadPreview() async throws -> InspectorPreview? {
        let loader = InspectorPreviews()
        switch content {
        case .file(let file):
            loader.open(file.url(in: worktreePath))
        case .diff(let diff):
            let snapshot = try await RepositoryFeed.shared.snapshot(at: worktreePath, source: source)
            guard let change = GitChange.matching(diff.path, in: snapshot.changes), diff.isStaged ? change.isStaged : change.isUnstaged else { return nil }
            loader.diff(change, in: diff.isStaged ? .staged : .unstaged, at: snapshot.root)
        case .browser, .unsupported:
            return nil
        }
        await source.load(loader)
        try Task.checkCancellation()
        if let error = loader.error { throw WorkspaceError(message: error) }
        return loader.current
    }
}
