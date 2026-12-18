import Foundation

struct WindowSeed: Codable, Hashable, Sendable {
    var id = UUID()
    var terminalID: UUID?
    var takesOver = false
}
