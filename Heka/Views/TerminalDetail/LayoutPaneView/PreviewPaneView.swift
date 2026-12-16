import SwiftUI

struct PreviewPaneView: View {
    @Environment(\.workspaceVisible) private var workspaceVisible

    @State private var phase = PanePhase.loading
    @State private var reloadTask: Task<Void, Never>?

    @Binding var preview: InspectorPreview?

    let paneID: UUID
    let edits: PaneEditBuffers
    let focus: () -> Void
    let content: PaneContent
    let worktreePath: String
    let source: any InspectorSource

    var body: some View {
        Group {
            switch preview {
            case .file(let file): TextPreviewSheet(preview: file, source: source)
            case .markdown(let file): MarkdownPreviewSheet(preview: file, root: worktreePath, source: source, edits: PaneEdits(buffers: edits, paneID: paneID, focus: focus)).id(file.id)
            case .rich(let file): RichPreviewSheet(preview: file, source: source).id(file.id)
            case .diff(let diff): DiffPreviewSheet(preview: diff, source: source)
            case nil: PaneUnavailableView(phase: phase, content: content) { reload() }
            }
        }
        .task(id: workspaceVisible) {
            guard workspaceVisible else { return }
            defer { reloadTask?.cancel() }
            for await _ in RepositoryFeed.shared.changes(at: worktreePath, source: source) { reload() }
        }
        .onDisappear { reloadTask?.cancel() }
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
        await loader.load(richPreview: { try await source.richPreview($0) }, readFile: { try await source.textContent($0) }, readDiff: { try await source.diff($0, in: $1, at: $2) })
        try Task.checkCancellation()
        if let error = loader.error { throw WorkspaceError(message: error) }
        return loader.current
    }
}
