import Foundation

enum AgentAccountCredentials {
    static func isSignedIn(_ account: AgentAccount) async -> Bool {
        switch account.agent {
        case .claude: await claudeIsSignedIn(directory: account.directory)
        case .codex: codexAuth(directory: account.directory) != nil || codexAPIKey(directory: account.directory)
        case .copilot, .openCode: false
        }
    }

    static func claudeIsSignedIn(directory: String) async -> Bool {
        let file = URL(fileURLWithPath: directory).appendingPathComponent(".credentials.json")
        if let data = try? Data(contentsOf: file), ClaudeCredentials.accessToken(in: data) != nil { return true }
        let service = ClaudeCredentials.keychainService(environment: ["CLAUDE_CONFIG_DIR": directory])
        let found = try? await ReadCommand.run(URL(fileURLWithPath: "/usr/bin/security"), ["find-generic-password", "-s", service],
                                               at: FileManager.default.homeDirectoryForCurrentUser.path, timeout: 10, limit: 65_536)
        return found != nil
    }

    static func claudeToken(directory: String) async -> String? {
        let service = ClaudeCredentials.keychainService(environment: ["CLAUDE_CONFIG_DIR": directory])
        if let data = try? await ReadCommand.run(URL(fileURLWithPath: "/usr/bin/security"), ["find-generic-password", "-s", service, "-w"],
                                                 at: FileManager.default.homeDirectoryForCurrentUser.path, timeout: 10, limit: 65_536),
           let token = ClaudeCredentials.accessToken(in: data) {
            return token
        }
        let file = URL(fileURLWithPath: directory).appendingPathComponent(".credentials.json")
        return (try? Data(contentsOf: file)).flatMap(ClaudeCredentials.accessToken)
    }

    static func codexAuth(directory: String) -> CodexAuth? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: directory).appendingPathComponent("auth.json")),
              let file = try? JSONDecoder().decode(CodexAuthFile.self, from: data),
              let token = file.tokens?.accessToken, !token.isEmpty else { return nil }
        return CodexAuth(accessToken: token, accountID: file.tokens?.accountID, email: file.tokens?.idToken.flatMap(email(inJWT:)))
    }

    static func codexAPIKey(directory: String) -> Bool {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: directory).appendingPathComponent("auth.json")),
              let file = try? JSONDecoder().decode(CodexAuthFile.self, from: data) else { return false }
        return file.apiKey?.isEmpty == false
    }

    static func email(inJWT token: String) -> String? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var payload = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        guard let data = Data(base64Encoded: payload),
              let claims = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return claims["email"] as? String
    }
}

struct CodexAuth: Sendable {
    let accessToken: String
    let accountID: String?
    let email: String?
}

struct CodexAuthFile: Decodable {
    struct Tokens: Decodable {
        let accessToken: String?
        let accountID: String?
        let idToken: String?
        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case accountID = "account_id"
            case idToken = "id_token"
        }
    }
    let tokens: Tokens?
    let apiKey: String?
    enum CodingKeys: String, CodingKey {
        case tokens
        case apiKey = "OPENAI_API_KEY"
    }
}
