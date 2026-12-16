import Foundation

enum NewEnvironmentKind: String, Identifiable, CaseIterable, Sendable {
    case workspace, container, ssh

    var needsContainerTool: Bool { self == .container }

    var id: Self { self }
}
