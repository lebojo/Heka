import Foundation

enum McpAppError: LocalizedError, Equatable, Sendable {
    case unsupported(String)
    case noContent
    case wrongType(String)
    case tooLarge
    case unreadable
    case toolRefused(String)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .unsupported(let agent): String(localized: "\(agent) does not let Heka open interactive views from its tools yet.")
        case .noContent: String(localized: "The MCP server returned no HTML for this view.")
        case .wrongType(let type): String(localized: "The MCP server returned a resource of type \(type), not an MCP App view.")
        case .tooLarge: String(localized: "The view is too large to open.")
        case .unreadable: String(localized: "The view’s HTML is not valid text.")
        case .toolRefused(let name): String(localized: "The view asked for the tool \(name), which it may not call.")
        case .failed(let message): message
        }
    }
}

struct McpAppDocument: Equatable, Sendable {
    static let maximumHTMLBytes = 4_194_304
    static let maximumResultBytes = 1_048_576
    static let mimeType = "text/html;profile=mcp-app"

    let html: String
    let policy: McpAppPolicy
    let input: RuntimeJSON
    let result: RuntimeJSON?
    let notices: [String]

    static func make(resource: RuntimeJSON?, input: RuntimeJSON?, result: RuntimeJSON?) throws -> McpAppDocument {
        guard let item = resource?["contents"]?.array?.first else { throw McpAppError.noContent }
        let type = (item["mimeType"]?.string ?? "").lowercased().filter { !$0.isWhitespace }
        guard type == mimeType else { throw McpAppError.wrongType(item["mimeType"]?.string ?? String(localized: "unknown")) }
        let html: String
        if let text = item["text"]?.string {
            html = text
        } else if let blob = item["blob"]?.string {
            guard let data = Data(base64Encoded: blob), let text = String(data: data, encoding: .utf8) else { throw McpAppError.unreadable }
            html = text
        } else {
            throw McpAppError.noContent
        }
        guard !html.isEmpty else { throw McpAppError.noContent }
        guard html.utf8.count <= maximumHTMLBytes else { throw McpAppError.tooLarge }
        var notices: [String] = []
        var delivered = result
        if let result, let size = try? result.data().count, size > maximumResultBytes {
            delivered = nil
            notices.append(String(localized: "The tool result is too large to hand to the view."))
        }
        let policy = McpAppPolicy(resourceMeta: item["_meta"])
        if !policy.deniedPermissions.isEmpty {
            notices.append(String(localized: "The view asked for \(policy.deniedPermissions.joined(separator: ", ")). Heka does not grant it."))
        }
        if policy.blockedSourceCount > 0 {
            notices.append(String(localized: "\(policy.blockedSourceCount) content sources requested by the view were blocked."))
        }
        return McpAppDocument(html: html, policy: policy, input: input ?? .object([:]), result: delivered, notices: notices)
    }
}

protocol McpAppRuntime: AnyObject, Sendable {
    func loadApp(_ app: McpAppReference) async throws -> McpAppDocument
    func callAppTool(_ app: McpAppReference, tool: String, arguments: RuntimeJSON) async throws -> RuntimeJSON
}
