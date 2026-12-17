import Foundation

enum AgentCatalog {
    static let agents: [AgentDefinition] = [
        entry("amp", "Amp", ["amp"], site: "https://ampcode.com"),
        entry("antigravity", "Antigravity", ["agy"], site: "https://github.com/google-antigravity/antigravity-cli"),
        entry("auggie", "Auggie", ["auggie"], resume: ["--continue"], prompt: [placeholder], site: "https://docs.augmentcode.com/cli/reference"),
        entry("autohand", "Autohand Code", ["autohand"], resume: ["resume", "--last"], site: "https://github.com/autohandai/code-cli"),
        entry("cline", "Cline", ["cline"], prompt: ["-i", placeholder], approvals: ["Approve tool "], site: "https://docs.cline.bot/cline-cli/cli-reference"),
        entry("codebuddy", "CodeBuddy", ["codebuddy"], resume: ["--continue"], prompt: [placeholder], site: "https://www.codebuddy.ai/docs/cli/cli-reference"),
        entry("codebuff", "Codebuff", ["codebuff"], site: "https://github.com/CodebuffAI/codebuff"),
        entry("command-code", "Command Code", ["cmd", "command-code"], resume: ["--continue"], prompt: [placeholder], site: "https://commandcode.ai/docs/reference/cli"),
        entry("continue", "Continue", ["cn"], resume: ["--resume"], site: "https://github.com/continuedev/continue/tree/main/extensions/cli"),
        entry("crush", "Crush", ["crush"], resume: ["--continue"], site: "https://github.com/charmbracelet/crush"),
        entry("cursor", "Cursor", ["cursor-agent"], site: "https://cursor.com/cli"),
        entry("devin", "Devin", ["devin"], resume: ["--continue"], prompt: ["--", placeholder], site: "https://docs.devin.ai/cli"),
        entry("droid", "Droid", ["droid"], resume: ["--resume"], prompt: [placeholder], site: "https://docs.factory.com/reference/cli-reference"),
        entry("freebuff", "Freebuff", ["freebuff"], site: "https://freebuff.com"),
        entry("gemini", "Gemini CLI", ["gemini"], resume: ["--resume", "latest"], prompt: ["-i", placeholder], site: "https://github.com/google-gemini/gemini-cli"),
        entry("goose", "Goose", ["goose"], arguments: ["session"], resume: ["session", "--resume"], prompt: ["run", "-s", "-t", placeholder],
              site: "https://github.com/block/goose"),
        entry("grok", "Grok", ["grok"], resume: ["--continue"], site: "https://docs.grok.com/build/overview"),
        entry("hermes", "Hermes Agent", ["hermes"], resume: ["--continue"], prompt: ["chat", "-q", placeholder], site: "https://github.com/NousResearch/hermes-agent"),
        entry("kilocode", "Kilo Code", ["kilo"], resume: ["--continue"], approvals: ["Action Required:"], site: "https://kilo.ai/docs/code-with-ai/platforms/cli"),
        entry("kimi", "Kimi", ["kimi"], resume: ["--continue"], site: "https://github.com/MoonshotAI/kimi-code"),
        entry("kiro", "Kiro", ["kiro-cli"], arguments: ["chat"], resume: ["chat", "--resume"], prompt: ["chat", placeholder],
              approvals: ["Trust this workspace?"], site: "https://kiro.dev/docs/reference/cli-commands/"),
        entry("mimo", "MiMo Code", ["mimo"], resume: ["--continue"], site: "https://github.com/XiaomiMiMo/MiMo-Code"),
        entry("mistral-vibe", "Mistral Vibe", ["vibe"], resume: ["--continue"], prompt: [placeholder], site: "https://github.com/mistralai/mistral-vibe"),
        entry("oh-my-pi", "oh-my-pi", ["omp"], site: "https://github.com/can1357/oh-my-pi"),
        entry("pi", "Pi", ["pi"], resume: ["--continue"], prompt: [placeholder], site: "https://github.com/badlogic/pi-mono/tree/main/packages/coding-agent"),
        entry("qwen", "Qwen Code", ["qwen"], site: "https://github.com/QwenLM/qwen-code"),
        entry("rovo-dev", "Rovo Dev", ["acli"], subcommand: "rovodev", arguments: ["rovodev", "run"], resume: ["rovodev", "run", "--restore"],
              site: "https://support.atlassian.com/rovo/docs/rovo-dev-cli-commands/"),
        entry("zcode", "ZCode", ["zcode"], site: "https://github.com/zai-org/ZCode"),
    ]

    private static let placeholder = AgentDefinition.promptPlaceholder
    private static let byID = Dictionary(agents.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

    static func definition(id: String) -> AgentDefinition? {
        byID[id]
    }

    private static func entry(_ id: String, _ name: String, _ executables: [String], subcommand: String? = nil, arguments: [String] = [],
                              resume: [String]? = nil, prompt: [String]? = nil, approvals: [String] = [], site: String) -> AgentDefinition {
        let launcher = [executables[0]]
        return AgentDefinition(id: id, name: name, executables: executables, command: launcher + arguments, subcommand: subcommand,
                               resumeCommand: resume.map { launcher + $0 }, promptCommand: prompt.map { launcher + $0 },
                               approvalPrompts: approvals, website: site)
    }
}

struct AgentMatcher: Equatable, Sendable {
    static let none = AgentMatcher(definitions: [])
    static let catalog = AgentMatcher(custom: [])

    let custom: [AgentDefinition]
    private let byExecutable: [String: AgentDefinition]

    init(custom: [AgentDefinition]) {
        self.init(definitions: AgentCatalog.agents, custom: custom)
    }

    init(definitions: [AgentDefinition], custom: [AgentDefinition] = []) {
        self.custom = custom
        var lookup: [String: AgentDefinition] = [:]
        for definition in definitions {
            for executable in definition.executables where lookup[executable] == nil { lookup[executable] = definition }
        }
        for definition in custom {
            for executable in definition.executables { lookup[executable] = definition }
        }
        byExecutable = lookup
    }

    static let evidence: [String: [String]] = [
        "amp": ["@sourcegraph/amp", "/.amp/"],
        "command-code": ["command-code", "/.commandcode/"],
        "continue": ["@continuedev/cli", "/.continue/"],
        "pi": ["@mariozechner/pi-coding-agent", "/.pi/"],
        "mistral-vibe": ["mistral-vibe", "/.vibe/"],
        "droid": ["@factory/cli", "/.factory/"],
        "kilocode": ["@kilocode/cli", "/.kilocode/"],
    ]
    static let ambiguousExecutables: Set<String> = ["amp", "cmd", "cn", "pi"]
    static let lookalikeCommands: [String: Set<String>] = [
        "goose": ["up", "down", "up-by-one", "up-to", "down-to", "redo", "reset", "status", "create", "fix", "validate", "version"],
    ]
    static let lookalikeScriptSuffixes: [String: [String]] = ["hermes": [".js", ".mjs", ".cjs", ".bc", ".hbc"]]

    static func isLookalike(_ definition: AgentDefinition, arguments: [String]) -> Bool {
        if let commands = lookalikeCommands[definition.id] {
            let words = arguments.dropFirst().filter { !$0.hasPrefix("-") }.prefix(3)
            if let first = words.first, !["session", "run"].contains(first), words.contains(where: commands.contains) { return true }
        }
        if let suffixes = lookalikeScriptSuffixes[definition.id] { return arguments.dropFirst().contains { argument in suffixes.contains { argument.hasSuffix($0) } } }
        return false
    }

    func agent(named names: [String], arguments: [String], executablePath: @autoclosure () -> String? = nil) -> AgentDefinition? {
        for name in names {
            guard let definition = byExecutable[name] else { continue }
            if let subcommand = definition.subcommand, !arguments.dropFirst().contains(subcommand) { continue }
            if !definition.isCustom, Self.isLookalike(definition, arguments: arguments) { continue }
            if !definition.isCustom, Self.ambiguousExecutables.contains(name), let proofs = Self.evidence[definition.id],
               !(arguments + [executablePath()].compactMap { $0 }).contains(where: { value in proofs.contains { value.contains($0) } }) { continue }
            return definition
        }
        return nil
    }
}

enum AgentLookup {
    static func name(of launcher: String, home: String = NSHomeDirectory()) -> String {
        launcher.hasPrefix("~/") ? home + launcher.dropFirst() : launcher
    }

    struct Probe: Equatable, Sendable {
        let name: String
        let subcommand: String?
        let proofs: [String]

        var token: String { subcommand.map { name + " " + $0 } ?? name }
        var isPlain: Bool { subcommand == nil && proofs.isEmpty }
    }

    static func probe(for definition: AgentDefinition, home: String) -> Probe {
        Probe(name: name(of: definition.launcher, home: home), subcommand: definition.subcommand,
              proofs: definition.isCustom ? [] : AgentMatcher.evidence[definition.id] ?? [])
    }

    static func script(for names: [String], probes: [Probe] = []) -> String {
        let unique = names.reduce(into: [String]()) { if !$1.isEmpty, !$0.contains($1) { $0.append($1) } }
        let quoted = unique.map(ShellWords.quoted).joined(separator: " ")
        let plain = "for name in \(quoted); do command -v \"$name\" >/dev/null 2>&1 && printf '%s\\n' \"$name\"; done;"
        return ([plain] + probes.map(check) + ["true"]).joined(separator: " ")
    }

    private static func check(_ probe: Probe) -> String {
        let name = ShellWords.quoted(probe.name)
        let report = "printf '%s\\n' \(ShellWords.quoted(probe.token))"
        if let subcommand = probe.subcommand {
            return "command -v \(name) >/dev/null 2>&1 && \(name) \(ShellWords.quoted(subcommand)) --help </dev/null >/dev/null 2>&1 && \(report);"
        }
        guard !probe.proofs.isEmpty else { return "command -v \(name) >/dev/null 2>&1 && \(report);" }
        let patterns = probe.proofs.map { "*\(ShellWords.quoted($0))*" }.joined(separator: "|")
        let folders = probe.proofs.filter { $0.hasPrefix("/.") && $0.hasSuffix("/") }.map { "[ -d \"$HOME\(ShellWords.quoted(String($0.dropLast())))\" ] && ok=1;" }.joined(separator: " ")
        return "ok=; p=$(command -v \(name) 2>/dev/null) && { r=$(readlink -f \"$p\" 2>/dev/null) || r=$p; case \"$r\" in \(patterns)) ok=1;; esac; }; \(folders) [ -n \"$ok\" ] && \(report);"
    }

    static func installed(in output: String) -> Set<String> {
        Set(output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) })
    }
}
