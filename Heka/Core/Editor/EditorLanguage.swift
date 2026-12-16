import Foundation

struct EditorLanguage: Equatable, Sendable {
    let name: String
    let languageID: String
    let tokenizer: String
    let commentPrefix: String?

    static func of(_ url: URL) -> EditorLanguage? {
        let name = url.lastPathComponent.lowercased()
        if let special = byFileName[name] { return special }
        return byExtension[url.pathExtension.lowercased()]
    }

    private static func make(_ name: String, _ id: String, _ tokenizer: String, _ comment: String?) -> EditorLanguage {
        EditorLanguage(name: name, languageID: id, tokenizer: tokenizer, commentPrefix: comment)
    }

    private static let swift = make("Swift", "swift", "swift", "//")
    private static let javascript = make("JavaScript", "javascript", "js", "//")
    private static let javascriptReact = make("JavaScript", "javascriptreact", "jsx", "//")
    private static let typescript = make("TypeScript", "typescript", "ts", "//")
    private static let typescriptReact = make("TypeScript", "typescriptreact", "tsx", "//")
    private static let python = make("Python", "python", "python", "#")
    private static let shell = make("Shell", "shellscript", "sh", "#")
    private static let c = make("C", "c", "c", "//")
    private static let cpp = make("C++", "cpp", "cpp", "//")
    private static let objectiveC = make("Objective-C", "objective-c", "c", "//")
    private static let objectiveCpp = make("Objective-C++", "objective-cpp", "cpp", "//")

    private static let byFileName: [String: EditorLanguage] = [
        "dockerfile": make("Dockerfile", "dockerfile", "sh", "#"),
        "makefile": make("Makefile", "makefile", "sh", "#"),
    ]

    private static let byExtension: [String: EditorLanguage] = [
        "swift": swift, "js": javascript, "mjs": javascript, "cjs": javascript, "jsx": javascriptReact,
        "ts": typescript, "mts": typescript, "cts": typescript, "tsx": typescriptReact,
        "py": python, "pyi": python, "sh": shell, "bash": shell, "zsh": shell,
        "c": c, "h": c, "cc": cpp, "cpp": cpp, "cxx": cpp, "hpp": cpp, "hh": cpp, "m": objectiveC, "mm": objectiveCpp,
        "go": make("Go", "go", "go", "//"), "rs": make("Rust", "rust", "rust", "//"),
        "java": make("Java", "java", "java", "//"), "kt": make("Kotlin", "kotlin", "kotlin", "//"),
        "cs": make("C#", "csharp", "cs", "//"), "rb": make("Ruby", "ruby", "ruby", "#"),
        "css": make("CSS", "css", "css", nil), "scss": make("SCSS", "scss", "scss", "//"),
        "json": make("JSON", "json", "json", nil), "jsonc": make("JSON", "jsonc", "jsonc", "//"),
        "yml": make("YAML", "yaml", "yaml", "#"), "yaml": make("YAML", "yaml", "yaml", "#"),
        "toml": make("TOML", "toml", "toml", "#"),
        "md": make("Markdown", "markdown", "markdown", nil), "html": make("HTML", "html", "html", nil),
    ]
}
