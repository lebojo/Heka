import Foundation

struct LanguageServerSpec: Equatable, Sendable {
    struct Candidate: Equatable, Sendable {
        let executable: String
        let arguments: [String]
        var viaXcrun = false
    }

    let id: String
    let name: String
    let candidates: [Candidate]
    let installHint: String

    var commandNames: String { candidates.map(\.executable).joined(separator: " / ") }

    var missingMessage: String {
        String(localized: "No language server found for \(name). Install \(installHint).")
    }

    static func of(_ language: EditorLanguage) -> LanguageServerSpec? {
        switch language.languageID {
        case "swift": swift
        case "javascript", "javascriptreact", "typescript", "typescriptreact": typescript
        case "go": go
        case "rust": rust
        case "python": python
        case "c", "cpp", "objective-c", "objective-cpp": clangd
        default: nil
        }
    }

    private static let swift = LanguageServerSpec(
        id: "swift", name: "Swift", candidates: [Candidate(executable: "sourcekit-lsp", arguments: [], viaXcrun: true)],
        installHint: "sourcekit-lsp (it comes with Xcode and the Swift toolchain)")
    private static let typescript = LanguageServerSpec(
        id: "typescript", name: "JavaScript and TypeScript", candidates: [Candidate(executable: "typescript-language-server", arguments: ["--stdio"])],
        installHint: "typescript-language-server (npm install -g typescript-language-server typescript)")
    private static let go = LanguageServerSpec(
        id: "go", name: "Go", candidates: [Candidate(executable: "gopls", arguments: [])], installHint: "gopls (go install golang.org/x/tools/gopls@latest)")
    private static let rust = LanguageServerSpec(
        id: "rust", name: "Rust", candidates: [Candidate(executable: "rust-analyzer", arguments: [])], installHint: "rust-analyzer (rustup component add rust-analyzer)")
    private static let python = LanguageServerSpec(
        id: "python", name: "Python",
        candidates: [Candidate(executable: "pyright-langserver", arguments: ["--stdio"]), Candidate(executable: "pylsp", arguments: [])],
        installHint: "pyright (npm install -g pyright) or pylsp (pip install python-lsp-server)")
    private static let clangd = LanguageServerSpec(
        id: "clangd", name: "C, C++ and Objective-C", candidates: [Candidate(executable: "clangd", arguments: []), Candidate(executable: "clangd", arguments: [], viaXcrun: true)],
        installHint: "clangd (brew install llvm, or the Xcode command line tools)")
}
