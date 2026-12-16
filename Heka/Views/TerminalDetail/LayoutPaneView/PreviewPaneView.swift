import SwiftUI

struct PreviewPaneView: View {
    @Environment(\.workspaceVisible) private var workspaceVisible
    @Environment(UnsavedEdits.self) private var unsavedEdits: UnsavedEdits?

    @State private var phase = PanePhase.loading

    @Binding var preview: InspectorPreview?

    let content: PaneContent
    let worktreePath: String
    let source: any InspectorSource

    var body: some View {
        Group {
            switch preview {
            case .file(let file): TextPreviewSheet(preview: file, source: source)
            case .markdown(let file): MarkdownPreviewSheet(preview: file, source: source).id(file.id)
            case .diff(let diff): DiffPreviewSheet(preview: diff)
            case nil: PaneUnavailableView(phase: phase, content: content) { Task { await reload() } }
            }
        }
        .task(id: workspaceVisible) {
            guard workspaceVisible else { return }
            for await _ in RepositoryFeed.shared.changes(at: worktreePath, source: source) { await reload() }
        }
    }

    private func reload() async {
        do { apply(try await loadPreview()) }
        catch is CancellationError { return }
        catch {
            if case .markdown(let current) = preview, unsavedEdits?.editors.contains(current.id) == true { return }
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
           current.text == new.text || unsavedEdits?.editors.contains(current.id) == true { return }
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
        case .unsupported:
            return nil
        }
        await loader.load(readFile: { try await source.textContent($0) }, readDiff: { try await source.diff($0, in: $1, at: $2) })
        try Task.checkCancellation()
        if let error = loader.error { throw WorkspaceError(message: error) }
        return loader.current
    }
}
