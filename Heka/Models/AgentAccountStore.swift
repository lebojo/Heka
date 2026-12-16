import Foundation
import Observation

@MainActor @Observable final class AgentAccountStore {
    enum SignIn: Equatable {
        case waiting
        case signedIn
        case failed(String)
    }

    private(set) var accounts: [AgentAccount] = []
    private(set) var activeIDs: [String: UUID] = [:]
    private(set) var signIns: [UUID: SignIn] = [:]
    private(set) var loadNotice: String?

    @ObservationIgnored let root: URL
    @ObservationIgnored var isInUse: @MainActor (AgentAccount) -> Bool = { _ in false }
    @ObservationIgnored var changed: @MainActor (ConversationAgent) -> Void = { _ in }
    @ObservationIgnored var accountsChanged: @MainActor ([AgentAccount]) -> Void = { _ in }
    @ObservationIgnored private var watchers: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private let isSignedIn: @Sendable (AgentAccount) async -> Bool
    @ObservationIgnored private let trash: (URL) throws -> Void

    init(root: URL = WorkspaceDisk.applicationDirectory.appendingPathComponent("Accounts", isDirectory: true),
         isSignedIn: @escaping @Sendable (AgentAccount) async -> Bool = { await AgentAccountCredentials.isSignedIn($0) },
         trash: @escaping (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) {
        self.root = root
        self.isSignedIn = isSignedIn
        self.trash = trash
        load()
    }

    private var file: URL { root.appendingPathComponent("accounts.json") }

    func accounts(for agent: ConversationAgent) -> [AgentAccount] {
        accounts.filter { $0.agent == agent }
    }

    func active(for agent: ConversationAgent) -> AgentAccount? {
        activeIDs[agent.rawValue].flatMap { id in accounts.first { $0.id == id } }
    }

    func activeDirectory(for agent: ConversationAgent) -> String? {
        active(for: agent)?.directory
    }

    func name(ofDirectory directory: String?, for agent: ConversationAgent) -> String? {
        guard let directory else { return nil }
        return accounts.first { $0.agent == agent && $0.directory == directory }?.name
    }

    func launchProblem(_ directory: String?, for agent: ConversationAgent) -> String? {
        guard let directory else { return nil }
        guard let account = accounts.first(where: { $0.agent == agent && $0.directory == directory }) else {
            return String(localized: "The \(agent.title) account this session used was removed from Heka, so it can’t be resumed with it. Add the account again in Settings → Agents → Accounts, or launch \(agent.title) with another account.")
        }
        guard agent.command(["agent"], inAccount: directory) != ["agent"] else {
            return String(localized: "The folder of the \(agent.title) account “\(account.name)” has an unusable path: \(directory). Heka didn’t launch \(agent.title), so it can’t bill another account. Remove the account and add it again in Settings → Agents → Accounts.")
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory, isDirectory: &isDirectory), isDirectory.boolValue else {
            return String(localized: "The folder of the \(agent.title) account “\(account.name)” is missing: \(directory). Heka didn’t launch \(agent.title), so it can’t bill another account. Restore the folder from the Trash, or remove the account and add it again in Settings → Agents → Accounts.")
        }
        guard FileManager.default.isReadableFile(atPath: directory), FileManager.default.isWritableFile(atPath: directory) else {
            return String(localized: "Heka can’t read and write the folder of the \(agent.title) account “\(account.name)”: \(directory). Heka didn’t launch \(agent.title), so it can’t bill another account. Fix the folder’s permissions, or choose another account in Settings → Agents → Accounts.")
        }
        return nil
    }

    func create(name: String, for agent: ConversationAgent) throws -> AgentAccount {
        guard agent.accountVariable != nil else {
            throw AgentAccountError(message: agent.accountsUnavailableReason ?? String(localized: "\(agent.title) supports a single account."))
        }
        let name = try AgentAccountRules.validatedName(name, for: agent, among: accounts)
        let id = UUID()
        let directory = root.appendingPathComponent(agent.rawValue, isDirectory: true)
            .appendingPathComponent(AgentAccountRules.folderName(for: name, id: id), isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        } catch {
            throw AgentAccountError(message: String(localized: "Couldn’t create the account folder in \(root.path): \(error.localizedDescription) Check the free space and the folder’s permissions, then try again."))
        }
        let account = AgentAccount(id: id, agent: agent, name: name, directory: directory.path)
        accounts.append(account)
        do { try save() } catch {
            accounts.removeAll { $0.id == id }
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
        accountsChanged(accounts)
        return account
    }

    func setActive(_ account: AgentAccount?, for agent: ConversationAgent) throws {
        let previous = activeIDs
        if let account { activeIDs[agent.rawValue] = account.id } else { activeIDs[agent.rawValue] = nil }
        do { try save() } catch {
            activeIDs = previous
            throw error
        }
        changed(agent)
    }

    func remove(_ account: AgentAccount) throws {
        guard !isInUse(account) else {
            throw AgentAccountError(message: String(localized: "Terminals still run \(account.agent.title) with “\(account.name)”. Close them, then remove the account."))
        }
        guard AgentAccountRules.isInside(account.directory, root: root) else {
            throw AgentAccountError(message: String(localized: "The folder of “\(account.name)” is outside Heka’s account folder, so Heka won’t touch it. Remove it by hand."))
        }
        let url = URL(fileURLWithPath: account.directory, isDirectory: true)
        let previous = (accounts, activeIDs)
        accounts.removeAll { $0.id == account.id }
        let wasActive = activeIDs[account.agent.rawValue] == account.id
        if wasActive { activeIDs[account.agent.rawValue] = nil }
        do { try save() } catch {
            (accounts, activeIDs) = previous
            throw error
        }
        if FileManager.default.fileExists(atPath: url.path) {
            do { try trash(url) } catch {
                (accounts, activeIDs) = previous
                try? save()
                throw AgentAccountError(message: String(localized: "Couldn’t move the folder of “\(account.name)” to the Trash: \(error.localizedDescription) The account is still listed."))
            }
        }
        watchers.removeValue(forKey: account.id)?.cancel()
        signIns[account.id] = nil
        accountsChanged(accounts)
        if wasActive { changed(account.agent) }
    }

    func watchSignIn(_ account: AgentAccount, interval: Duration = .seconds(5), timeout: Duration = .seconds(600)) {
        watchers[account.id]?.cancel()
        signIns[account.id] = .waiting
        let check = isSignedIn
        watchers[account.id] = Task(priority: .utility) { [weak self] in
            let deadline = ContinuousClock.now + timeout
            while !Task.isCancelled, ContinuousClock.now < deadline {
                do { try await Task.sleep(for: interval) } catch { return }
                if await check(account) {
                    guard !Task.isCancelled else { return }
                    self?.finishSignIn(account, .signedIn)
                    return
                }
            }
            guard !Task.isCancelled else { return }
            self?.finishSignIn(account, .failed(Self.timeoutMessage(for: account, after: timeout)))
        }
    }

    static func timeoutMessage(for account: AgentAccount, after timeout: Duration) -> String {
        let minutes = Int(timeout.components.seconds / 60)
        let variable = account.agent.accountVariable ?? ""
        let message = String(localized: "No \(account.agent.title) sign-in appeared in the folder of “\(account.name)” after \(minutes) minutes. Sign in again from the terminal. If you already did, this version of \(account.agent.title) may ignore \(variable): remove the account.")
        guard account.agent == .codex else { return message }
        return message + " " + String(localized: "Heka looks for auth.json in that folder: if Codex stores its sign-in in the system keychain instead, set cli_auth_credentials_store = \"file\" in config.toml in that folder and sign in again.")
    }

    private func finishSignIn(_ account: AgentAccount, _ result: SignIn) {
        watchers[account.id] = nil
        guard accounts.contains(where: { $0.id == account.id }) else { return }
        signIns[account.id] = result
        if result == .signedIn { accountsChanged(accounts) }
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            let decoded = try AgentAccountRules.decode(try Data(contentsOf: file), root: root)
            accounts = decoded.file.accounts
            activeIDs = decoded.file.active
            if decoded.ignored > 0 {
                loadNotice = String(localized: "Heka ignored \(decoded.ignored) account(s) whose folder is outside \(root.path).")
            }
        } catch {
            let aside = file.appendingPathExtension("invalid")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: file, to: aside)
            loadNotice = String(localized: "Heka couldn’t read the list of accounts (\(error.localizedDescription)). It keeps the file as \(aside.lastPathComponent) and uses the default accounts.")
        }
    }

    private func save() throws {
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(AgentAccountFile(accounts: accounts, active: activeIDs)).write(to: file, options: .atomic)
        } catch {
            throw AgentAccountError(message: String(localized: "Couldn’t save the accounts: \(error.localizedDescription) Check the free space and the permissions of \(root.path)."))
        }
    }
}
