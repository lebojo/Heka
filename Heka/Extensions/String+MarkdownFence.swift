import Foundation

extension String {
    func markdownFenced(language: String = "") -> String {
        var longest = 0, run = 0
        for character in self { run = character == "`" ? run + 1 : 0; longest = max(longest, run) }
        let fence = String(repeating: "`", count: max(3, longest + 1))
        return fence + language + "\n" + self + "\n" + fence
    }
}
