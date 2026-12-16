import Foundation
import Security

enum BotDisk {
    static let readLimit = 64 * 1024
    static let soulTemplate = "# Soul\n\nStanding instructions for this bot: tone, rules, how to work in this project.\n"
    static let memoryTemplate = "# Memory\n\nNotes this bot keeps between requests.\n"

    static var directory: URL { WorkspaceDisk.applicationDirectory.appendingPathComponent("Bots", isDirectory: true) }

    static func folder(of bot: UUID, in directory: URL = directory) -> URL {
        directory.appendingPathComponent(bot.uuidString, isDirectory: true)
    }

    static func soulURL(of bot: UUID, in directory: URL = directory) -> URL { folder(of: bot, in: directory).appendingPathComponent("SOUL.md") }

    static func memoryURL(of bot: UUID, in directory: URL = directory) -> URL { folder(of: bot, in: directory).appendingPathComponent("MEMORY.md") }

    static func ensureFiles(of bot: UUID, in directory: URL = directory) throws {
        try FileManager.default.createDirectory(at: folder(of: bot, in: directory), withIntermediateDirectories: true)
        for (url, template) in [(soulURL(of: bot, in: directory), soulTemplate), (memoryURL(of: bot, in: directory), memoryTemplate)]
        where !FileManager.default.fileExists(atPath: url.path) {
            try Data(template.utf8).write(to: url, options: .withoutOverwriting)
        }
    }

    static func knowledge(of bot: UUID, in directory: URL = directory) -> BotKnowledge {
        BotKnowledge(soul: read(soulURL(of: bot, in: directory)), memory: read(memoryURL(of: bot, in: directory)),
                     memoryPath: memoryURL(of: bot, in: directory).path)
    }

    static func remove(_ bot: UUID, in directory: URL = directory) {
        try? FileManager.default.removeItem(at: folder(of: bot, in: directory))
    }

    private static func read(_ url: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        return String(decoding: (try? handle.read(upToCount: readLimit)) ?? Data(), as: UTF8.self)
    }
}

struct KeychainBotSecrets: BotSecretStore {
    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "ch.jordanchap.heka.bots", kSecAttrAccount as String: account]
    }

    func value(for account: String) throws -> String? {
        var query = query(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status != errSecItemNotFound else { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw BotConnectorError.failed(String(localized: "Couldn’t read the bot’s credentials from the keychain (error \(status)). Unlock the keychain, then try again.")) }
        return String(decoding: data, as: UTF8.self)
    }

    func save(_ value: String, for account: String) throws {
        let attributes = [kSecValueData as String: Data(value.utf8)]
        var status = SecItemUpdate(query(account) as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = query(account).merging(attributes) { $1 }
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw BotConnectorError.failed(String(localized: "Couldn’t save the credentials to the keychain (error \(status)).")) }
    }

    func delete(_ account: String) throws {
        let status = SecItemDelete(query(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw BotConnectorError.failed(String(localized: "Couldn’t remove the credentials from the keychain (error \(status)).")) }
    }
}
