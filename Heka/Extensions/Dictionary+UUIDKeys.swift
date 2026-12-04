import Foundation

extension Dictionary where Key == UUID {
    var keyedByUUIDString: [String: Value] {
        Dictionary<String, Value>(uniqueKeysWithValues: map { ($0.key.uuidString, $0.value) })
    }
}

extension Dictionary where Key == String {
    var keyedByUUID: [UUID: Value] {
        Dictionary<UUID, Value>(compactMap { key, value in UUID(uuidString: key).map { ($0, value) } }, uniquingKeysWith: { first, _ in first })
    }
}
