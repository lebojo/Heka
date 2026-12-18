import Foundation

struct MarkdownImageScope: Equatable, Sendable {
    enum Target: Equatable, Sendable {
        case local(URL)
        case remote(URL)
        case outside
        case unsupported
    }

    let document: URL
    let root: URL

    init(document: URL, root: URL?) {
        self.document = document
        self.root = root ?? document.deletingLastPathComponent()
    }

    func target(for reference: URL) -> Target {
        switch reference.scheme?.lowercased() {
        case "http", "https": return reference.host() == nil ? .unsupported : .remote(reference)
        case "file": return local(reference.path(percentEncoded: false), isAbsolute: true, fallsBackToRoot: false)
        case nil:
            let path = reference.path(percentEncoded: false)
            guard !path.isEmpty, reference.host() == nil else { return .unsupported }
            return local(path, isAbsolute: path.hasPrefix("/"), fallsBackToRoot: true)
        default: return .unsupported
        }
    }

    private func local(_ path: String, isAbsolute: Bool, fallsBackToRoot: Bool) -> Target {
        let folder = document.deletingLastPathComponent().path
        let candidates = isAbsolute ? [path] + (fallsBackToRoot ? [root.path + path] : []) : [folder + "/" + path]
        for candidate in candidates {
            guard let normalized = EnvironmentPathMap.normalized(candidate),
                  EnvironmentPathGuard.confined(normalized, within: [root.path]) != nil else { continue }
            return .local(URL(fileURLWithPath: normalized))
        }
        return .outside
    }

    static func hasRemoteImages(in text: String) -> Bool {
        text.contains(#/!\[[^\]]*\]\(\s*<?https?:[/]{2}/#.ignoresCase())
            || (text.contains(#/!\[[^\]]*\]\[[^\]]*\]/#) && text.contains(#/(?m)^[ ]{0,3}\[[^\]]+\]:\s*<?https?:[/]{2}/#.ignoresCase()))
    }
}
