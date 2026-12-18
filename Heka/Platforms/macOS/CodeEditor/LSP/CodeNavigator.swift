#if os(macOS)
import Foundation
import Observation

@MainActor @Observable final class CodeNavigator {
    private(set) var activity: String?
    private(set) var notice: String?

    let unavailableReason: String?
    let root: URL

    @ObservationIgnored private let client: LanguageServerClient?
    @ObservationIgnored private let url: URL
    @ObservationIgnored private weak var buffer: EditorBuffer?

    static func hasRunningServer(for url: URL, language: EditorLanguage?, root: URL) -> Bool {
        language.flatMap(LanguageServerSpec.of).map { LanguageServers.shared.hasClient(for: $0, root: root) } ?? false
    }

    static func resolvedRoot(of url: URL, root: URL?) -> URL {
        root ?? GitRepository.containing(url.path)?.root ?? url.deletingLastPathComponent()
    }

    init(url: URL, language: EditorLanguage?, root: URL?, supportsNavigation: Bool, buffer: EditorBuffer) {
        self.url = url
        self.buffer = buffer
        let root = Self.resolvedRoot(of: url, root: root)
        self.root = root
        guard supportsNavigation else {
            client = nil
            unavailableReason = String(localized: "Code navigation is available on This Mac.")
            return
        }
        guard let language, let spec = LanguageServerSpec.of(language) else {
            client = nil
            unavailableReason = String(localized: "Code navigation isn’t available for this kind of file.")
            return
        }
        let client = LanguageServers.shared.client(for: spec, root: root)
        self.client = client
        unavailableReason = nil
        client.attach(url, languageID: language.languageID, owner: ObjectIdentifier(self)) { [weak buffer] in buffer?.text ?? "" }
    }

    var status: String? {
        if let unavailableReason { return unavailableReason }
        if let activity { return activity }
        if let client {
            switch client.lifecycle.state {
            case .starting: return String(localized: "Starting the \(client.spec.name) language server…")
            case .indexing(let title): return title ?? String(localized: "The language server is indexing…")
            case .timedOut: return String(localized: "The language server didn’t answer in time. It may still be indexing: try again in a moment.")
            case .crashed(let reason): return String(localized: "The language server stopped: \(reason) It restarts on your next request.")
            case .unavailable(let message), .failed(let message): return message
            case .idle, .ready: break
            }
        }
        return notice
    }

    func definition(at offset: Int) async -> [LSPLocation] {
        await perform(offset, activity: String(localized: "Looking up the definition…"), empty: String(localized: "No definition found.")) { client, position in
            try await client.definition(of: self.url, at: position)
        } ?? []
    }

    func references(at offset: Int) async -> [LSPLocation] {
        await perform(offset, activity: String(localized: "Finding references…"), empty: String(localized: "No references found.")) { client, position in
            try await client.references(of: self.url, at: position)
        } ?? []
    }

    func hover(at offset: Int) async -> String? {
        await perform(offset, activity: String(localized: "Looking up documentation…"), empty: String(localized: "No documentation here.")) { client, position in
            try await client.hover(at: self.url, position).map { [$0] } ?? []
        }?.first
    }

    func isInsideWorktree(_ location: URL) -> Bool {
        let prefix = root.resolvingSymlinksInPath().path
        return location.resolvingSymlinksInPath().path.hasPrefix(prefix.hasSuffix("/") ? prefix : prefix + "/")
    }

    func rebased(_ location: URL) -> URL {
        let resolvedRoot = root.resolvingSymlinksInPath().path
        let prefix = resolvedRoot.hasSuffix("/") ? resolvedRoot : resolvedRoot + "/"
        let path = location.resolvingSymlinksInPath().path
        guard path.hasPrefix(prefix) else { return location }
        return URL(fileURLWithPath: root.path).appending(path: String(path.dropFirst(prefix.count)))
    }

    func willChange(_ range: NSRange, replacement: String) {
        guard let client, let buffer, client.isOpen(url) else { return }
        let index = buffer.lineIndex()
        let change = LSPRange(start: index.position(at: range.location), end: index.position(at: range.location + range.length))
        let url = url
        let owner = ObjectIdentifier(self)
        Task { await client.didChange(url, owner: owner, range: change, text: replacement) }
    }

    func replaced(with text: String) {
        guard let client else { return }
        let url = url
        let owner = ObjectIdentifier(self)
        Task { await client.didChange(url, owner: owner, range: nil, text: text) }
    }

    func saved() {
        guard let client else { return }
        let url = url
        let owner = ObjectIdentifier(self)
        Task { await client.didSave(url, owner: owner) }
    }

    func close() async {
        guard let client else { return }
        await client.detach(url, owner: ObjectIdentifier(self))
        LanguageServers.shared.release(client)
    }

    private func perform<T>(_ offset: Int, activity message: String, empty: String,
                            _ operation: (LanguageServerClient, LSPPosition) async throws -> [T]) async -> [T]? {
        notice = nil
        guard let client, let buffer else { return nil }
        let position = buffer.lineIndex().position(at: offset)
        activity = message
        defer { activity = nil }
        do {
            await client.activate(url, owner: ObjectIdentifier(self))
            let result = try await operation(client, position)
            if result.isEmpty { notice = empty }
            return result.isEmpty ? nil : result
        } catch {
            notice = error.localizedDescription
            return nil
        }
    }
}
#endif
