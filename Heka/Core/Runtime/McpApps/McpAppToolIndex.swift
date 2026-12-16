import Foundation

struct McpAppToolIndex: Equatable, Sendable {
    struct Tool: Equatable, Sendable {
        let server: String
        let name: String
        let resourceURI: String?
        let isCallableByApp: Bool
    }

    static let maximumTools = 2_000
    static let maximumURILength = 2_048

    private(set) var tools: [String: Tool] = [:]

    init() {}

    init(status: RuntimeJSON?) {
        for server in status?["mcpServers"]?.array ?? [] {
            guard let serverName = server["name"]?.string else { continue }
            for tool in server["tools"]?.array ?? [] {
                guard tools.count < Self.maximumTools, let name = tool["name"]?.string else { continue }
                let meta = tool["_meta"]
                let interface = meta?["ui"]
                let uri = Self.validURI(interface?["resourceUri"]?.string ?? meta?["ui/resourceUri"]?.string)
                let audience = interface?["visibility"]?.array?.compactMap(\.string)
                tools[Self.qualifiedName(server: serverName, tool: name)] = Tool(server: serverName, name: name, resourceURI: uri,
                                                                                 isCallableByApp: audience?.contains("app") ?? true)
            }
        }
    }

    static func qualifiedName(server: String, tool: String) -> String {
        "mcp__\(normalized(server))__\(normalized(tool))"
    }

    static func validURI(_ uri: String?) -> String? {
        guard let uri, uri.hasPrefix("ui://"), uri.utf8.count <= maximumURILength,
              !uri.unicodeScalars.contains(where: { $0 == " " || CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return uri
    }

    func tool(server: String, name: String) -> Tool? {
        tools[Self.qualifiedName(server: server, tool: name)]
    }

    func reference(forToolNamed qualifiedName: String, callID: String) -> McpAppReference? {
        guard let tool = tools[qualifiedName], let uri = tool.resourceURI else { return nil }
        return McpAppReference(server: tool.server, tool: tool.name, resourceURI: uri, callID: callID)
    }

    private static func normalized(_ name: String) -> String {
        String(name.unicodeScalars.map { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == "_" || scalar == "-") ? Character(scalar) : "_"
        })
    }
}
