import Foundation

enum McpAppBridge {
    static let protocolVersion = "2026-01-26"
    static let maximumMessageBytes = 262_144
    static let maximumToolNameLength = 200
    static let maximumLinkLength = 2_048
    static let heightRange = 40.0...800.0
    static let defaultHeight = 240.0

    enum Message: Equatable, Sendable {
        case initialize(id: RuntimeJSON)
        case initialized
        case sizeChanged(height: Double)
        case openLink(id: RuntimeJSON, url: URL)
        case callTool(id: RuntimeJSON, name: String, arguments: RuntimeJSON)
        case ping(id: RuntimeJSON)
        case refuse(id: RuntimeJSON, code: Int, message: String)
        case rejected(String)
        case ignored
    }

    struct Context: Sendable {
        let tool: String
        let callID: String
        let isDark: Bool
        let version: String
        var locale = Locale.current.identifier.replacingOccurrences(of: "_", with: "-")
        var timeZone = TimeZone.current.identifier
    }

    static func decode(_ text: String) -> Message {
        guard text.utf8.count <= maximumMessageBytes else {
            return .rejected(String(localized: "The view sent a message larger than \(maximumMessageBytes / 1_024) KB. Heka ignored it."))
        }
        guard let message = try? RuntimeJSON(data: Data(text.utf8)), message.object != nil, message["jsonrpc"]?.string == "2.0" else {
            return .rejected(String(localized: "The view sent a message Heka could not read. Heka ignored it."))
        }
        guard let method = message["method"]?.string else { return .ignored }
        let id = message["id"].flatMap(validID)
        let params = message["params"]
        switch (method, id) {
        case ("ui/notifications/initialized", nil): return .initialized
        case ("ui/notifications/size-changed", nil): return sizeChange(params)
        case (_, nil): return .ignored
        case ("ui/initialize", let id?): return .initialize(id: id)
        case ("ping", let id?): return .ping(id: id)
        case ("ui/open-link", let id?): return openLink(params, id: id)
        case ("tools/call", let id?): return callTool(params, id: id)
        case (_, let id?): return .refuse(id: id, code: -32601, message: String(localized: "Heka does not support \(method) for interactive views."))
        }
    }

    static func clampedHeight(_ height: Double) -> Double? {
        guard height.isFinite else { return nil }
        return min(max(height, heightRange.lowerBound), heightRange.upperBound)
    }

    static func initializeResult(for context: Context) -> RuntimeJSON {
        ["protocolVersion": .string(protocolVersion),
         "hostInfo": ["name": "Heka", "version": .string(context.version)],
         "hostCapabilities": ["openLinks": [:], "serverTools": [:]],
         "hostContext": ["toolInfo": ["id": .string(context.callID), "tool": ["name": .string(context.tool), "inputSchema": ["type": "object"]]],
                         "theme": context.isDark ? "dark" : "light",
                         "displayMode": "inline",
                         "availableDisplayModes": ["inline"],
                         "containerDimensions": ["maxHeight": .number(heightRange.upperBound)],
                         "locale": .string(context.locale),
                         "timeZone": .string(context.timeZone),
                         "userAgent": .string("Heka/\(context.version)"),
                         "platform": "desktop",
                         "deviceCapabilities": ["touch": false, "hover": true]]]
    }

    static func toolResult(content: RuntimeJSON?, structured: RuntimeJSON?, isError: Bool) -> RuntimeJSON {
        var fields: [String: RuntimeJSON] = ["content": content ?? .array([])]
        if let structured, !structured.isNull { fields["structuredContent"] = structured }
        if isError { fields["isError"] = true }
        return .object(fields)
    }

    static func response(id: RuntimeJSON, result: RuntimeJSON) -> String {
        encode(["jsonrpc": "2.0", "id": id, "result": result])
    }

    static func error(id: RuntimeJSON, code: Int, message: String) -> String {
        encode(["jsonrpc": "2.0", "id": id, "error": ["code": .number(Double(code)), "message": .string(message)]])
    }

    static func notification(_ method: String, _ params: RuntimeJSON) -> String {
        encode(["jsonrpc": "2.0", "method": .string(method), "params": params])
    }

    private static func encode(_ message: RuntimeJSON) -> String {
        (try? message.data()).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    private static func validID(_ id: RuntimeJSON) -> RuntimeJSON? {
        switch id {
        case .string(let value): value.utf8.count <= 128 ? id : nil
        case .number(let value): value.isFinite ? id : nil
        default: nil
        }
    }

    private static func sizeChange(_ params: RuntimeJSON?) -> Message {
        guard let height = params?["height"]?.number, let clamped = clampedHeight(height) else { return .ignored }
        return .sizeChanged(height: clamped)
    }

    private static func openLink(_ params: RuntimeJSON?, id: RuntimeJSON) -> Message {
        guard let text = params?["url"]?.string, text.utf8.count <= maximumLinkLength, let url = URL(string: text),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host?.isEmpty == false else {
            return .refuse(id: id, code: -32602, message: String(localized: "Only http and https links can be opened."))
        }
        return .openLink(id: id, url: url)
    }

    private static func isToolNameByte(_ byte: UInt8) -> Bool {
        (byte >= 48 && byte <= 57) || (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) || byte == 95 || byte == 46 || byte == 45
    }

    private static func callTool(_ params: RuntimeJSON?, id: RuntimeJSON) -> Message {
        guard let name = params?["name"]?.string, !name.isEmpty, name.utf8.count <= maximumToolNameLength,
              name.utf8.allSatisfy(isToolNameByte) else {
            return .refuse(id: id, code: -32602, message: String(localized: "The tool name is missing or not valid."))
        }
        let arguments = params?["arguments"] ?? .object([:])
        guard arguments.object != nil else {
            return .refuse(id: id, code: -32602, message: String(localized: "The tool arguments must be an object."))
        }
        return .callTool(id: id, name: name, arguments: arguments)
    }
}
