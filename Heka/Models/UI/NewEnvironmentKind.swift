import Foundation

enum NewEnvironmentKind: String, Identifiable, Sendable {
    case container, ssh

    var id: Self { self }
}
