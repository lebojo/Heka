import Foundation

struct HekaWorkspace: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id = UUID()
    var name: String
    var symbol: SidebarSymbol? = nil
    var tint: SidebarTint? = nil
    let environmentID: UUID

    var isDefault: Bool { id == environmentID }

    var isMain: Bool { id == HekaEnvironment.mainID }

    static var main: HekaWorkspace {
        HekaWorkspace(id: HekaEnvironment.mainID, name: String(localized: "This Mac"), environmentID: HekaEnvironment.mainID)
    }
}

extension HekaWorkspace {
    init(defaultFor environment: HekaEnvironment) {
        self.init(id: environment.id, name: environment.name, environmentID: environment.id)
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        symbol = try? values.decodeIfPresent(SidebarSymbol.self, forKey: .symbol)
        tint = try? values.decodeIfPresent(SidebarTint.self, forKey: .tint)
        environmentID = try values.decode(UUID.self, forKey: .environmentID)
    }

    func displaySymbol(in environment: HekaEnvironment?) -> SidebarSymbol {
        symbol ?? (isDefault ? environment?.symbol : nil) ?? (environment?.isContainer == true ? .cube : isDefault ? .laptop : .briefcase)
    }
}
