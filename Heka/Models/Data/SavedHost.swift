import Foundation

struct SavedHost: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var name: String
    var addresses: [String]
    let pairingAccount: String
    var relay: RelayServer?

    init(id: UUID = UUID(), name: String, addresses: [String], pairingAccount: String? = nil, relay: RelayServer? = nil) {
        self.id = id
        self.name = name
        self.addresses = addresses
        self.pairingAccount = pairingAccount ?? "remotePairingCode.\(id.uuidString)"
        self.relay = relay
    }

    var relayPasswordAccount: String { "relayPassword.\(id.uuidString)" }

    var summary: String {
        (addresses + [relay.map { String(localized: "via \($0.address)") }].compactMap(\.self)).joined(separator: ", ")
    }

    func routes(relayPassword: String?, relayFirst: Bool) -> [RemoteRoute] {
        let direct = addresses.map(RemoteRoute.direct)
        guard let relay, let relayPassword, !relayPassword.isEmpty else { return direct }
        let relayed = RemoteRoute.relay(RelayRoute(server: relay, hostID: id.uuidString, password: relayPassword))
        return relayFirst ? [relayed] + direct : direct + [relayed]
    }

    func preferring(_ route: RemoteRoute) -> SavedHost {
        guard case .direct(let address) = route else { return self }
        var host = self
        host.addresses = [address] + addresses.filter { $0 != address }
        return host
    }
}
