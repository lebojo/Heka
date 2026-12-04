import Foundation

enum AgentOutputFormat: String {
    case json
    case toon

    static func extract(from arguments: [String], environment: [String: String]) throws -> (arguments: [String], format: AgentOutputFormat) {
        var remaining: [String] = []
        var chosen: String?
        var index = 0
        while index < arguments.count, arguments[index] != "--" {
            guard arguments[index] == "--format" else { remaining.append(arguments[index]); index += 1; continue }
            guard index + 1 < arguments.count, arguments[index + 1] != "--" else { throw WorkspaceError(message: String(localized: "Missing value for --format.")) }
            chosen = arguments[index + 1]
            index += 2
        }
        remaining.append(contentsOf: arguments[index...])
        let value = chosen ?? environment["HEKA_FORMAT"].flatMap { $0.isEmpty ? nil : $0 }
        guard let value else { return (remaining, .json) }
        guard let format = AgentOutputFormat(rawValue: value.lowercased()) else {
            throw WorkspaceError(message: String(localized: "Unknown format: \(value). Use toon or json."))
        }
        return (remaining, format)
    }

    func render(_ data: Data) -> String {
        if self == .toon, let text = try? ToonEncoder.encode(data) { return text }
        return String(decoding: data, as: UTF8.self)
    }
}
