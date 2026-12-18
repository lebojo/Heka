import Foundation

struct DisplayOwnership: Equatable, Sendable {
    private(set) var wanted: [UUID: UUID] = [:]
    private(set) var owners: [UUID: UUID] = [:]
    private var order: [UUID] = []

    func owner(of key: UUID) -> UUID? { owners[key] }

    func displays(_ window: UUID) -> Bool {
        wanted[window].map { owners[$0] == window } ?? false
    }

    func shownElsewhere(_ window: UUID) -> UUID? {
        guard let key = wanted[window], let owner = owners[key], owner != window else { return nil }
        return owner
    }

    mutating func show(_ key: UUID?, in window: UUID) {
        if !order.contains(window) { order.append(window) }
        let previous = wanted[window]
        wanted[window] = key
        if let previous, previous != key, owners[previous] == window { release(previous) }
        if let key, owners[key] == nil { owners[key] = window }
    }

    mutating func claim(_ key: UUID, for window: UUID) {
        show(key, in: window)
        owners[key] = window
    }

    mutating func remove(_ window: UUID) {
        let owned = owners.filter { $0.value == window }.map(\.key)
        wanted[window] = nil
        order.removeAll { $0 == window }
        for key in owned { release(key) }
    }

    private mutating func release(_ key: UUID) {
        owners[key] = order.first { wanted[$0] == key }
    }
}
