import Foundation
import Observation

@MainActor @Observable final class InspectorPreviews {
    enum Request: Equatable, Sendable {
        case file(URL)
        case diff(GitChange, scope: GitChangeScope = .unstaged, root: String)
    }

    var current: InspectorPreview?
    var error: String?
    private(set) var request: Request?

    var isLoading: Bool { request != nil }

    func open(_ url: URL) { submit(.file(url)) }

    func diff(_ change: GitChange, in scope: GitChangeScope = .unstaged, at root: String) {
        submit(.diff(change, scope: scope, root: root))
    }

    func load(readFile: @Sendable (URL) async throws -> TextContent,
              readDiff: @Sendable (GitChange, GitChangeScope, String) async throws -> GitDiff) async {
        guard let request else { return }
        do {
            switch request {
            case .file(let url): current = try await filePreview(url, readFile: readFile)
            case .diff(let change, let scope, let root):
                let diff = try await readDiff(change, scope, root)
                current = .diff(DiffPreview(diff: diff, rendering: try await rendering(of: diff, at: root, readFile: readFile)))
            }
        }
        catch is CancellationError { return }
        catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
        self.request = nil
    }

    private func filePreview(_ url: URL, readFile: @Sendable (URL) async throws -> TextContent) async throws -> InspectorPreview {
        let content = try await readFile(url)
        guard url.isMarkdown else { return .file(TextPreview(title: url.lastPathComponent, text: content.previewText, url: url)) }
        return .markdown(MarkdownFilePreview(url: url, content: content))
    }

    private func rendering(of diff: GitDiff, at root: String, readFile: @Sendable (URL) async throws -> TextContent) async throws -> DiffRendering {
        guard diff.path.isMarkdownPath else { return .unsupported }
        do { return .text(try await readFile(URL(fileURLWithPath: root).appendingPathComponent(diff.path))) }
        catch is CancellationError { throw CancellationError() }
        catch CocoaError.fileReadNoSuchFile { return .unsupported }
        catch { return .failed(error.localizedDescription) }
    }

    private func submit(_ request: Request) {
        guard self.request == nil else { return }
        self.request = request
    }
}
