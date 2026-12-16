import Foundation
import Observation

@MainActor @Observable final class InspectorPreviews {
    enum Request: Equatable, Sendable {
        case file(URL)
        case diff(GitChange, scope: GitChangeScope = .unstaged, root: String)
        case review(ReviewThread, bases: [ComparisonBranch], root: String)
    }

    var current: InspectorPreview?
    var error: String?
    private(set) var request: Request?

    var isLoading: Bool { request != nil }

    func open(_ url: URL) { submit(.file(url)) }

    func diff(_ change: GitChange, in scope: GitChangeScope = .unstaged, at root: String) {
        submit(.diff(change, scope: scope, root: root))
    }

    func review(_ thread: ReviewThread, against bases: [ComparisonBranch], at root: String) {
        submit(.review(thread, bases: bases, root: root))
    }

    func load(richPreview: @Sendable (URL) async throws -> RichFilePreview? = { _ in nil },
              readFile: @Sendable (URL) async throws -> TextContent,
              readEditable: (@Sendable (URL) async throws -> TextContent)? = nil,
              readDiff: @Sendable (GitChange, GitChangeScope, String) async throws -> GitDiff) async {
        guard let request else { return }
        do {
            switch request {
            case .file(let url):
                current = try await filePreview(url, richPreview: richPreview, readFile: readFile, readEditable: readEditable)
            case .diff(let change, let scope, let root):
                let diff = try await readDiff(change, scope, root)
                var preview = DiffPreview(diff: diff, rendering: try await rendering(of: diff, at: root, readFile: readFile), covered: scope.sectionKinds)
                preview.origin = DiffOrigin(change: change, scope: scope, root: root)
                current = .diff(preview)
            case .review(let thread, let bases, let root):
                let diff = try await reviewDiff(of: thread, against: bases, at: root, readDiff: readDiff)
                current = .diff(DiffPreview(diff: diff, rendering: try await rendering(of: diff, at: root, readFile: readFile), review: thread,
                                                covered: [.committed]))
            }
        }
        catch is CancellationError { return }
        catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
        self.request = nil
    }

    var diffRoot: String? {
        guard case .diff(let shown)? = current else { return nil }
        return shown.origin?.root
    }

    func refreshDiff(readFile: @Sendable (URL) async throws -> TextContent,
                     readDiff: @Sendable (GitChange, GitChangeScope, String) async throws -> GitDiff) async {
        guard case .diff(let shown)? = current, let origin = shown.origin,
              let diff = try? await readDiff(origin.change, origin.scope, origin.root),
              let rendering = try? await rendering(of: diff, at: origin.root, readFile: readFile), !Task.isCancelled,
              case .diff(let still)? = current, still.id == shown.id else { return }
        var refreshed = DiffPreview(diff: diff, rendering: rendering, covered: shown.covered)
        refreshed.origin = shown.origin
        refreshed.id = shown.id
        current = .diff(refreshed)
    }

    private func filePreview(_ url: URL, richPreview: @Sendable (URL) async throws -> RichFilePreview?,
                             readFile: @Sendable (URL) async throws -> TextContent,
                             readEditable: (@Sendable (URL) async throws -> TextContent)?) async throws -> InspectorPreview {
        let rich = url.isMarkdown ? nil : try await richPreview(url)
        switch FileOpenRoute.decide(isMarkdown: url.isMarkdown, rich: rich?.kind, canEdit: readEditable != nil) {
        case .rich: return .rich(rich!)
        case .markdown: return .markdown(MarkdownFilePreview(url: url, content: try await readFile(url)))
        case .editor: return .file(TextPreview(title: url.lastPathComponent, content: try await readEditable!(url), url: url))
        case .text: return .file(TextPreview(title: url.lastPathComponent, content: try await readFile(url), url: url))
        }
    }

    private func rendering(of diff: GitDiff, at root: String, readFile: @Sendable (URL) async throws -> TextContent) async throws -> DiffRendering {
        guard diff.path.isMarkdownPath else { return .unsupported }
        do { return .text(try await readFile(URL(fileURLWithPath: root).appendingPathComponent(diff.path))) }
        catch is CancellationError { throw CancellationError() }
        catch CocoaError.fileReadNoSuchFile { return .unsupported }
        catch { return .failed(error.localizedDescription) }
    }

    private func reviewDiff(of thread: ReviewThread, against bases: [ComparisonBranch], at root: String,
                            readDiff: @Sendable (GitChange, GitChangeScope, String) async throws -> GitDiff) async throws -> GitDiff {
        guard let change = thread.change else { throw WorkspaceError(message: String(localized: "This comment isn’t attached to a file.")) }
        var firstError: (any Error)?
        for base in bases {
            do { return try await readDiff(change, .branch(base), root) }
            catch is CancellationError { throw CancellationError() }
            catch { firstError = firstError ?? error }
        }
        throw firstError ?? WorkspaceError(message: String(localized: "Choose a branch to compare with."))
    }

    private func submit(_ request: Request) {
        guard self.request == nil else { return }
        self.request = request
    }
}
