import Foundation

extension URL {
    var isMarkdown: Bool { pathExtension.isMarkdownExtension }
}

extension String {
    var isMarkdownPath: Bool { (self as NSString).pathExtension.isMarkdownExtension }

    fileprivate var isMarkdownExtension: Bool {
        ["md", "markdown", "mdown", "mkd", "mkdn"].contains(lowercased())
    }
}
