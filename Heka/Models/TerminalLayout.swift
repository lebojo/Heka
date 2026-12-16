import CoreGraphics
import Foundation

enum SplitAxis: String, Codable, Sendable {
    case horizontal, vertical
}

enum DropEdge: Sendable {
    case leading, trailing, top, bottom

    var axis: SplitAxis {
        switch self {
        case .leading, .trailing: .horizontal
        case .top, .bottom: .vertical
        }
    }

    var insertsBefore: Bool { self == .leading || self == .top }

    init(location: CGPoint, in size: CGSize) {
        let x = size.width > 0 ? min(max(location.x / size.width, 0), 1) : 0.5
        let y = size.height > 0 ? min(max(location.y / size.height, 0), 1) : 0.5
        let horizontal: DropEdge = x < 0.5 ? .leading : .trailing
        let vertical: DropEdge = y < 0.5 ? .top : .bottom
        self = min(x, 1 - x) <= min(y, 1 - y) ? horizontal : vertical
    }
}

struct DiffPane: Codable, Hashable, Sendable {
    var path: String
    var isStaged = false
}

struct FilePane: Codable, Hashable, Sendable {
    var path: String

    func url(in root: String) -> URL {
        path.hasPrefix("/") ? URL(fileURLWithPath: path) : URL(fileURLWithPath: root).appendingPathComponent(path)
    }

    static func path(of url: URL, in root: String) -> String {
        let prefix = root.hasSuffix("/") ? root : root + "/"
        return url.path.hasPrefix(prefix) ? String(url.path.dropFirst(prefix.count)) : url.path
    }
}

struct BrowserPane: Codable, Hashable, Sendable {
    var url: String
}

enum JSONValue: Codable, Hashable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Double.self) { self = .number(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode([JSONValue].self) { self = .array(value) }
        else { self = .object(try container.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }
}

struct UnsupportedPane: Hashable, Sendable {
    var kind: String
    var version: Int
    var payload: JSONValue
}

enum PaneContent: Hashable, Sendable {
    case diff(DiffPane)
    case file(FilePane)
    case browser(BrowserPane)
    case unsupported(UnsupportedPane)

    static let diffVersion = 1
    static let fileVersion = 1
    static let browserVersion = 1
}

struct LayoutPane: Codable, Hashable, Identifiable, Sendable {
    private enum CodingKeys: String, CodingKey {
        case id, kind, version, payload
    }

    var id = UUID()
    var content: PaneContent

    init(id: UUID = UUID(), content: PaneContent) {
        self.id = id
        self.content = content
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        let kind = try container.decode(String.self, forKey: .kind)
        let version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        let known: PaneContent? = switch kind {
        case "diff" where version <= PaneContent.diffVersion: (try? container.decode(DiffPane.self, forKey: .payload)).map(PaneContent.diff)
        case "file" where version <= PaneContent.fileVersion: (try? container.decode(FilePane.self, forKey: .payload)).map(PaneContent.file)
        case "browser" where version <= PaneContent.browserVersion: (try? container.decode(BrowserPane.self, forKey: .payload)).map(PaneContent.browser)
        default: nil
        }
        content = try known ?? .unsupported(UnsupportedPane(kind: kind, version: version,
                                                            payload: container.decodeIfPresent(JSONValue.self, forKey: .payload) ?? .null))
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        switch content {
        case .diff(let payload):
            try container.encode("diff", forKey: .kind)
            try container.encode(PaneContent.diffVersion, forKey: .version)
            try container.encode(payload, forKey: .payload)
        case .file(let payload):
            try container.encode("file", forKey: .kind)
            try container.encode(PaneContent.fileVersion, forKey: .version)
            try container.encode(payload, forKey: .payload)
        case .browser(let payload):
            try container.encode("browser", forKey: .kind)
            try container.encode(PaneContent.browserVersion, forKey: .version)
            try container.encode(payload, forKey: .payload)
        case .unsupported(let pane):
            try container.encode(pane.kind, forKey: .kind)
            try container.encode(pane.version, forKey: .version)
            try container.encode(pane.payload, forKey: .payload)
        }
    }
}

indirect enum TerminalLayout: Codable, Equatable, Identifiable, Sendable {
    case terminal(UUID)
    case pane(LayoutPane)
    case split(SplitAxis, [TerminalLayout], id: UUID = UUID())

    private enum CodingKeys: String, CodingKey {
        case terminal, pane, split
    }

    private enum TerminalKeys: String, CodingKey {
        case id = "_0"
    }

    private enum SplitKeys: String, CodingKey {
        case axis = "_0", children = "_1", id
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if container.contains(.terminal) {
            let terminal = try container.nestedContainer(keyedBy: TerminalKeys.self, forKey: .terminal)
            self = .terminal(try terminal.decode(UUID.self, forKey: .id))
        } else if container.contains(.pane) {
            self = .pane(try container.decode(LayoutPane.self, forKey: .pane))
        } else {
            let split = try container.nestedContainer(keyedBy: SplitKeys.self, forKey: .split)
            self = .split(try split.decode(SplitAxis.self, forKey: .axis), try split.decode([TerminalLayout].self, forKey: .children),
                          id: try split.decodeIfPresent(UUID.self, forKey: .id) ?? UUID())
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .terminal(let id):
            var terminal = container.nestedContainer(keyedBy: TerminalKeys.self, forKey: .terminal)
            try terminal.encode(id, forKey: .id)
        case .pane(let pane):
            try container.encode(pane, forKey: .pane)
        case .split(let axis, let children, let id):
            var split = container.nestedContainer(keyedBy: SplitKeys.self, forKey: .split)
            try split.encode(axis, forKey: .axis)
            try split.encode(children, forKey: .children)
            try split.encode(id, forKey: .id)
        }
    }

    var id: UUID {
        switch self {
        case .terminal(let id), .split(_, _, let id): id
        case .pane(let pane): pane.id
        }
    }

    var firstTerminalID: UUID { terminalIDs.first ?? id }

    var terminalIDs: [UUID] {
        var ids: [UUID] = []
        visitLeaves { if case .terminal(let id) = $0 { ids.append(id) } }
        return ids
    }

    var panes: [LayoutPane] {
        var panes: [LayoutPane] = []
        visitLeaves { if case .pane(let pane) = $0 { panes.append(pane) } }
        return panes
    }

    var leaves: [TerminalLayout] {
        var leaves: [TerminalLayout] = []
        visitLeaves { leaves.append($0) }
        return leaves
    }

    var leafIDs: [UUID] { leaves.map(\.id) }

    var isLeaf: Bool {
        if case .split = self { false } else { true }
    }

    var isSplit: Bool { leafIDs.count > 1 }

    var hasTerminal: Bool { leaf { if case .terminal = $0 { true } else { false } } != nil }

    var isGroup: Bool { isSplit && hasTerminal }

    var withoutPanes: TerminalLayout? {
        switch self {
        case .terminal: self
        case .pane: nil
        case .split(let axis, let children, let id): Self.normalised(axis, children.compactMap(\.withoutPanes), id: id)
        }
    }

    var axis: SplitAxis? {
        if case .split(let axis, _, _) = self { axis } else { nil }
    }

    func contains(_ id: UUID) -> Bool { leaf(id) != nil }

    func leaf(_ id: UUID) -> TerminalLayout? { leaf { $0.id == id } }

    func pane(_ id: UUID) -> LayoutPane? {
        if case .pane(let pane) = leaf(id) { pane } else { nil }
    }

    func neighbour(of id: UUID) -> UUID? {
        let ids = terminalIDs
        guard let index = ids.firstIndex(of: id) else { return nil }
        return index > 0 ? ids[index - 1] : ids.dropFirst().first
    }

    func splitting(_ id: UUID, with newID: UUID, axis: SplitAxis) -> TerminalLayout {
        switch self {
        case .terminal, .pane:
            return self.id == id ? .split(axis, [self, .terminal(newID)]) : self
        case .split(let current, var children, let splitID):
            if current == axis, let index = children.firstIndex(where: { $0.isLeaf && $0.id == id }) {
                children.insert(.terminal(newID), at: index + 1)
                return .split(current, children, id: splitID)
            }
            return .split(current, children.map { $0.splitting(id, with: newID, axis: axis) }, id: splitID)
        }
    }

    func replacingPane(_ id: UUID, with content: PaneContent) -> TerminalLayout {
        switch self {
        case .terminal: self
        case .pane(let pane): pane.id == id ? .pane(LayoutPane(id: id, content: content)) : self
        case .split(let axis, let children, let splitID): .split(axis, children.map { $0.replacingPane(id, with: content) }, id: splitID)
        }
    }

    func removing(_ id: UUID) -> TerminalLayout? {
        switch self {
        case .terminal, .pane:
            return self.id == id ? nil : self
        case .split(let axis, let children, let splitID):
            return Self.normalised(axis, children.compactMap { $0.removing(id) }, id: splitID)
        }
    }

    func inserting(_ id: UUID, beside target: UUID, edge: DropEdge) -> TerminalLayout {
        inserting(.terminal(id), beside: target, edge: edge)
    }

    func inserting(_ leaf: TerminalLayout, beside target: UUID, edge: DropEdge) -> TerminalLayout {
        guard leaf.isLeaf, leaf.id != target, contains(target), !contains(leaf.id) else { return self }
        return placing(leaf, beside: target, edge: edge)
    }

    func moving(_ id: UUID, beside target: UUID, edge: DropEdge) -> TerminalLayout {
        moving(leaf(id) ?? .terminal(id), beside: target, edge: edge)
    }

    func moving(_ leaf: TerminalLayout, beside target: UUID, edge: DropEdge) -> TerminalLayout {
        guard leaf.id != target, contains(target), let remaining = removing(leaf.id) else { return self }
        let moved = remaining.inserting(leaf, beside: target, edge: edge)
        return moved.hasShape(of: self) ? self : moved
    }

    private func placing(_ leaf: TerminalLayout, beside target: UUID, edge: DropEdge) -> TerminalLayout {
        switch self {
        case .terminal, .pane:
            guard id == target else { return self }
            return .split(edge.axis, edge.insertsBefore ? [leaf, self] : [self, leaf])
        case .split(let axis, var children, let splitID):
            if axis == edge.axis, let index = children.firstIndex(where: { $0.isLeaf && $0.id == target }) {
                children.insert(leaf, at: edge.insertsBefore ? index : index + 1)
                return .split(axis, children, id: splitID)
            }
            return Self.normalised(axis, children.map { $0.placing(leaf, beside: target, edge: edge) }, id: splitID) ?? self
        }
    }

    private func visitLeaves(_ visit: (TerminalLayout) -> Void) {
        if case .split(_, let children, _) = self { children.forEach { $0.visitLeaves(visit) } } else { visit(self) }
    }

    private func leaf(where matches: (TerminalLayout) -> Bool) -> TerminalLayout? {
        guard case .split(_, let children, _) = self else { return matches(self) ? self : nil }
        for child in children {
            if let found = child.leaf(where: matches) { return found }
        }
        return nil
    }

    private func hasShape(of other: TerminalLayout) -> Bool {
        switch (self, other) {
        case (.split(let axis, let children, _), .split(let otherAxis, let otherChildren, _)):
            axis == otherAxis && children.count == otherChildren.count && zip(children, otherChildren).allSatisfy { $0.hasShape(of: $1) }
        case (.split, _), (_, .split):
            false
        default:
            id == other.id
        }
    }

    private static func normalised(_ axis: SplitAxis, _ children: [TerminalLayout], id: UUID) -> TerminalLayout? {
        let flattened = children.flatMap { child -> [TerminalLayout] in
            if case .split(axis, let grandchildren, _) = child { grandchildren } else { [child] }
        }
        return flattened.count > 1 ? .split(axis, flattened, id: id) : flattened.first
    }
}
