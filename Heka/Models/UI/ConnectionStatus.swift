import Foundation

enum ConnectionStatus: Equatable, Sendable {
    case idle
    case testing
    case connected(String)
    case failed(String)

    static func result(of operation: () async throws -> String) async -> ConnectionStatus {
        do { return .connected(try await operation()) }
        catch is CancellationError { return .idle }
        catch { return .failed(WorkItemError.describe(error)) }
    }
}
