import Foundation

struct SavedHost: Codable, Equatable, Identifiable, Sendable {
    private enum CodingKeys: String, CodingKey {
        case id, name, addresses, pairingAccount, isScanned, relay
    }

    let id: UUID
    var name: String
    var addresses: [String]
    let pairingAccount: String
    let isScanned: Bool
    var relay: RelayServer?

    init(id: UUID = UUID(), name: String, addresses: [String], pairingAccount: String? = nil, isScanned: Bool = false,
         relay: RelayServer? = nil) {
        self.id = id
        self.name = name
        self.addresses = addresses
        self.pairingAccount = pairingAccount ?? "remotePairingCode.\(id.uuidString)"
        self.isScanned = isScanned
        self.relay = relay
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        addresses = try container.decode([String].self, forKey: .addresses)
        pairingAccount = try container.decode(String.self, forKey: .pairingAccount)
        isScanned = try container.decodeIfPresent(Bool.self, forKey: .isScanned) ?? false
        relay = try container.decodeIfPresent(RelayServer.self, forKey: .relay)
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

    func matches(_ invitation: PairingInvitation) -> Bool {
        id == invitation.hostID || !isScanned && !Set(addresses).isDisjoint(with: invitation.addresses)
    }

    func preferring(_ route: RemoteRoute) -> SavedHost {
        guard case .direct(let address) = route else { return self }
        var host = self
        host.addresses = [address] + addresses.filter { $0 != address }
        return host
    }
}
