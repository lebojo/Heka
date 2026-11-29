import Foundation

struct RelayServer: Codable, Equatable, Hashable, Sendable {
    static let defaultPort: UInt16 = 7443

    let host: String
    let port: UInt16

    init?(_ text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !value.contains("://"), !value.contains(where: \.isWhitespace) else { return nil }
        let host: Substring
        let port: Substring?
        if value.hasPrefix("[") {
            guard let close = value.firstIndex(of: "]") else { return nil }
            host = value[value.index(after: value.startIndex)..<close]
            let rest = value[value.index(after: close)...]
            guard rest.isEmpty || rest.hasPrefix(":") else { return nil }
            port = rest.isEmpty ? nil : rest.dropFirst()
        } else if value.count(where: { $0 == ":" }) == 1, let colon = value.firstIndex(of: ":") {
            host = value[..<colon]
            port = value[value.index(after: colon)...]
        } else {
            host = Substring(value)
            port = nil
        }
        guard !host.isEmpty, host.count <= 253 else { return nil }
        guard let number = port.map({ UInt16($0) }) ?? Self.defaultPort, number > 0 else { return nil }
        self.host = String(host)
        self.port = number
    }

    var address: String {
        let host = host.contains(":") ? "[\(host)]" : host
        return port == Self.defaultPort ? host : "\(host):\(port)"
    }
}

struct RelayAccess: Equatable, Sendable {
    let server: RelayServer
    let password: String

    func route(to hostID: UUID) -> RelayRoute {
        RelayRoute(server: server, hostID: hostID.uuidString, password: password)
    }
}

struct RelayRoute: Equatable, Sendable {
    let server: RelayServer
    let hostID: String
    let password: String
}

enum RemoteRoute: Equatable, Sendable {
    case direct(String)
    case relay(RelayRoute)
}
