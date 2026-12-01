import Foundation
import CryptoKit

enum UsageService {
    private static let session = URLSession(configuration: {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return configuration
    }())

    @concurrent static func fetch(_ provider: UsageProvider) async throws -> ProviderUsage? {
        switch provider {
        case .claude: try await fetchClaude()
        case .codex: try await fetchCodex()
        case .copilot: try await fetchCopilot()
        case .openCode: try await fetchOpenCode()
        }
    }

    private static func fetchClaude() async throws -> ProviderUsage? {
        guard let token = await claudeToken() else { return nil }
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("claude-code/2.1.0", forHTTPHeaderField: "User-Agent")
        return try ProviderUsage.claude(from: try await load(request, provider: .claude))
    }

    private static func fetchCodex() async throws -> ProviderUsage? {
        guard let auth = codexAuth() else { return nil }
        var request = URLRequest(url: URL(string: "https://chatgpt.com/backend-api/wham/usage")!)
        request.setValue("Bearer \(auth.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("codex-cli", forHTTPHeaderField: "User-Agent")
        request.setValue("codex-1", forHTTPHeaderField: "OpenAI-Beta")
        if let account = auth.accountID { request.setValue(account, forHTTPHeaderField: "ChatGPT-Account-Id") }
        return try ProviderUsage.codex(from: try await load(request, provider: .codex))
    }

    private static func fetchCopilot() async throws -> ProviderUsage? {
        guard let token = await gitHubToken() else { return nil }
        var request = URLRequest(url: URL(string: "https://api.github.com/copilot_internal/user")!)
        request.setValue("token \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Heka", forHTTPHeaderField: "User-Agent")
        let data = try await load(request, provider: .copilot)
        return try ProviderUsage.copilot(from: data, records: copilotRecords(since: Date().addingTimeInterval(-32 * 86_400)))
    }

    private static func fetchOpenCode() async throws -> ProviderUsage? {
        let server = OpenCodeRuntimeServer.shared
        do {
            let sessions = try await server.request("GET", "/api/session", query: [URLQueryItem(name: "limit", value: "50")])
            let limits = try? await server.request("GET", "/api/experimental/usage/limits")
            await server.releaseWhenIdle()
            return try ProviderUsage.openCode(sessions: try sessions.data(), limits: try? limits?.data())
        } catch {
            await server.releaseWhenIdle()
            throw error
        }
    }

    private static func load(_ request: URLRequest, provider: UsageProvider) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200..<300: return data
        case 401 where provider == .copilot:
            throw UsageError(message: String(localized: "GitHub sign-in expired. Run “gh auth login” in a terminal to renew it."))
        case 403 where provider == .copilot, 404 where provider == .copilot:
            throw UsageError(message: String(localized: "This GitHub account has no Copilot access."))
        case 401, 403: throw UsageError(message: String(localized: "\(provider.title) sign-in expired. Relaunch \(provider.title) in a terminal to renew it."))
        case 429: throw UsageError(message: String(localized: "Too many requests. Retrying automatically in a few minutes."))
        default: throw UsageError(message: String(localized: "The \(provider.title) service responded with \(status)."))
        }
    }

    private static func claudeToken() async -> String? {
        let security = URL(fileURLWithPath: "/usr/bin/security")
        let home = FileManager.default.homeDirectoryForCurrentUser
        if let data = try? await ReadCommand.run(security, ["find-generic-password", "-s", ClaudeCredentials.keychainService(), "-w"],
                                                 at: home.path, timeout: 10, limit: 65_536),
           let token = ClaudeCredentials.accessToken(in: data) {
            return token
        }
        let directory = ClaudeTranscript.configDirectory(home: home)
        return (try? Data(contentsOf: directory.appendingPathComponent(".credentials.json"))).flatMap(ClaudeCredentials.accessToken)
    }

    private static func gitHubToken() async -> String? {
        let environment = ProcessInfo.processInfo.environment
        if let token = ["COPILOT_GITHUB_TOKEN", "GH_TOKEN", "GITHUB_TOKEN"].lazy.compactMap({ environment[$0] }).first(where: { !$0.isEmpty }) {
            return token
        }
        guard let gh = ReadCommand.executable("gh"),
              let data = try? await ReadCommand.run(gh, ["auth", "token", "--hostname", "github.com"],
                                                    at: FileManager.default.homeDirectoryForCurrentUser.path, timeout: 10, limit: 4_096) else { return nil }
        let token = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return token.isEmpty ? nil : token
    }

    private static func copilotRecords(since date: Date) -> [CopilotUsageRecord] {
        let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".copilot/session-state", isDirectory: true)
        let sessions = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return sessions.flatMap { session -> [CopilotUsageRecord] in
            let log = session.appendingPathComponent("events.jsonl")
            guard let modified = try? log.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, modified >= date,
                  let data = try? Data(contentsOf: log, options: .mappedIfSafe) else { return [] }
            return CopilotUsageRecord.records(inLog: data)
        }
    }

    private static func codexAuth() -> CodexAuth? {
        let directory = ProcessInfo.processInfo.environment["CODEX_HOME"].map(URL.init(fileURLWithPath:))
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("auth.json")),
              let file = try? JSONDecoder().decode(CodexAuthFile.self, from: data),
              let token = file.tokens?.accessToken, !token.isEmpty else { return nil }
        return CodexAuth(accessToken: token, accountID: file.tokens?.accountID)
    }
}

struct UsageError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

enum ClaudeCredentials {
    static func keychainService(environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        let service = "Claude Code-credentials"
        let directory = environment["CLAUDE_SECURESTORAGE_CONFIG_DIR"] ?? environment["CLAUDE_CONFIG_DIR"] ?? ""
        guard !directory.isEmpty else { return service }
        let digest = SHA256.hash(data: Data(directory.precomposedStringWithCanonicalMapping.utf8))
        return service + "-" + digest.prefix(4).map { String(format: "%02x", $0) }.joined()
    }

    static func accessToken(in data: Data) -> String? {
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let file = try? JSONDecoder().decode(File.self, from: Data(text.utf8)),
              let token = file.claudeAiOauth?.accessToken, !token.isEmpty else { return nil }
        return token
    }

    private struct File: Decodable {
        struct OAuth: Decodable { let accessToken: String? }
        let claudeAiOauth: OAuth?
    }
}

private struct CodexAuth {
    let accessToken: String
    let accountID: String?
}

private struct CodexAuthFile: Decodable {
    struct Tokens: Decodable {
        let accessToken: String?
        let accountID: String?
        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case accountID = "account_id"
        }
    }
    let tokens: Tokens?
}
