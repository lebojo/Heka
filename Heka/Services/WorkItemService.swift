import Foundation

enum WorkItemHTTP {
    static let timeout: TimeInterval = 20

    static func decode<Value: Decodable>(_ type: Value.Type, from data: Data) throws -> Value {
        do { return try JSONDecoder().decode(type, from: data) }
        catch { throw WorkItemError.unreadable(error.localizedDescription) }
    }
}
