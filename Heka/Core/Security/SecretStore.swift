import Foundation
import Security
import Synchronization

enum SecretStore {
    enum Account: String, Sendable {
        case linearAPIKey = "linear.apiKey"
        case jiraAPIToken = "jira.apiToken"
    }

    struct Failure: LocalizedError, Equatable, Sendable {
        enum Operation: Sendable { case read, save, delete }

        let operation: Operation
        let status: OSStatus

        var errorDescription: String? {
            switch operation {
            case .read: String(localized: "Couldn’t read the credentials from the keychain (error \(status)). Unlock the keychain, then try again.")
            case .save: String(localized: "Couldn’t save the credentials to the keychain (error \(status)). Unlock the keychain, then try again.")
            case .delete: String(localized: "Couldn’t remove the credentials from the keychain (error \(status)).")
            }
        }
    }

    private static let service = "ch.jordanchap.heka.tasks"
    private static let volatile = Mutex<[String: String]>([:])

    private static var isVolatile: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["HEKA_STATE_DIRECTORY"] != nil
        #else
        false
        #endif
    }

    private static func query(_ account: Account) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account.rawValue]
    }

    @concurrent static func load(_ account: Account) async throws -> String? {
        if isVolatile { return volatile.withLock { $0[account.rawValue] } }
        var query = query(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status != errSecItemNotFound else { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw Failure(operation: .read, status: status) }
        return String(decoding: data, as: UTF8.self)
    }

    @concurrent static func save(_ secret: String, for account: Account) async throws {
        guard !secret.isEmpty else { return try await delete(account) }
        if isVolatile { return volatile.withLock { $0[account.rawValue] = secret } }
        let value = [kSecValueData as String: Data(secret.utf8)]
        var status = SecItemUpdate(query(account) as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            var item = query(account).merging(value) { $1 }
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(operation: .save, status: status) }
    }

    @concurrent static func delete(_ account: Account) async throws {
        if isVolatile { return volatile.withLock { $0[account.rawValue] = nil } }
        let status = SecItemDelete(query(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(operation: .delete, status: status) }
    }
}
