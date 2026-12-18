import Foundation
import Observation

@MainActor @Observable final class UsageStore {
    private(set) var states: [UsageProvider: UsageState] = Dictionary(uniqueKeysWithValues: UsageProvider.allCases.map { ($0, .loading) })
    private(set) var isRefreshing = false
    private(set) var lastRefresh: Date?
    private(set) var pendingSignIns: Set<UsageProvider> = []
    private(set) var providers: [UsageProvider]

    private(set) var accountStates: [String: UsageState] = [:]

    typealias Query = @Sendable (UsageProvider) async throws -> ProviderUsage?
    typealias AccountQuery = @Sendable (UsageProvider, String) async throws -> ProviderUsage?
    @ObservationIgnored private let query: Query
    @ObservationIgnored private let accountQuery: AccountQuery
    @ObservationIgnored var accounts: AgentAccountStore?
    @ObservationIgnored private var accountLoads: [String: Date] = [:]
    @ObservationIgnored private var refreshingAccounts: Set<UsageProvider> = []
    @ObservationIgnored private var signInTasks: [UsageProvider: Task<Void, Never>] = [:]

    init(providers: [UsageProvider] = UsageProvider.allCases, query: @escaping Query = { try await UsageService.fetch($0) },
         accountQuery: @escaping AccountQuery = { try await UsageService.fetch($0, accountDirectory: $1) }) {
        self.providers = providers
        self.query = query
        self.accountQuery = accountQuery
    }

    private func activeDirectory(of provider: UsageProvider) -> String? {
        accounts?.activeDirectory(for: provider.agent)
    }

    private func runner(for provider: UsageProvider, directory: String?) -> @Sendable () async throws -> ProviderUsage? {
        let query = query, accountQuery = accountQuery
        return { if let directory { try await accountQuery(provider, directory) } else { try await query(provider) } }
    }

    private static func key(_ provider: UsageProvider, _ directory: String?) -> String {
        provider.rawValue + ":" + (directory ?? "")
    }

    func accountState(of provider: UsageProvider, directory: String?) -> UsageState {
        directory == activeDirectory(of: provider) ? state(for: provider) : accountStates[Self.key(provider, directory)] ?? .loading
    }

    func activeAccountChanged(_ provider: UsageProvider) async {
        states[provider] = .loading
        await load([provider])
    }

    func refreshAccounts(of provider: UsageProvider, minimumAge: TimeInterval = 300) async {
        guard let accounts, !refreshingAccounts.contains(provider) else { return }
        let active = activeDirectory(of: provider)
        let directories = ([nil] + accounts.accounts(for: provider.agent).map(\.directory) as [String?]).filter { $0 != active }
        let stale = directories.filter { Date().timeIntervalSince(accountLoads[Self.key(provider, $0)] ?? .distantPast) >= minimumAge }
        guard !stale.isEmpty else { return }
        refreshingAccounts.insert(provider)
        defer { refreshingAccounts.remove(provider) }
        let known = Set(directories.map { Self.key(provider, $0) })
        accountStates = accountStates.filter { !$0.key.hasPrefix(provider.rawValue + ":") || known.contains($0.key) }
        await withTaskGroup(of: (String?, Result<ProviderUsage?, Error>).self) { group in
            for directory in stale {
                let run = runner(for: provider, directory: directory)
                group.addTask { (directory, await Result { try await run() }) }
            }
            for await (directory, result) in group where !Task.isCancelled {
                let key = Self.key(provider, directory)
                accountLoads[key] = Date()
                switch result {
                case .success(let usage?): accountStates[key] = .loaded(usage)
                case .success(nil): accountStates[key] = .signedOut
                case .failure(let error):
                    guard !(error is CancellationError), (error as? URLError)?.code != .cancelled else { continue }
                    accountStates[key] = .failed(error.localizedDescription, last: accountStates[key]?.usage)
                }
            }
        }
    }

    func directoriesWithRoom(for provider: UsageProvider) -> [String?] {
        guard state(for: provider).usage?.isLimitReached == true, let accounts else { return [] }
        let active = activeDirectory(of: provider)
        let directories: [String?] = [nil] + accounts.accounts(for: provider.agent).map(\.directory)
        return directories.filter { $0 != active && accountState(of: provider, directory: $0).usage?.hasRoom == true }
    }

    var connectedProviders: [UsageProvider] {
        providers.filter { state(for: $0).usage != nil || state(for: $0).error != nil }
    }

    var isSignedOutEverywhere: Bool {
        !providers.isEmpty && providers.allSatisfy { state(for: $0) == .signedOut }
    }

    func setInstalled(_ agents: [ConversationAgent]) async {
        let installed = UsageProvider.allCases.filter { agents.contains($0.agent) }
        guard installed != providers else { return }
        let added = installed.filter { !providers.contains($0) }
        providers = installed
        await load(added)
    }

    func watchSignIn(_ provider: UsageProvider) {
        signInTasks[provider]?.cancel()
        signInTasks[provider] = Task(priority: .utility) { await waitForSignIn(provider) }
    }

    func waitForSignIn(_ provider: UsageProvider, interval: Duration = .seconds(5), timeout: Duration = .seconds(600)) async {
        pendingSignIns.insert(provider)
        defer { pendingSignIns.remove(provider) }
        let deadline = ContinuousClock.now + timeout
        while !Task.isCancelled, ContinuousClock.now < deadline {
            do { try await Task.sleep(for: interval) } catch { return }
            let directory = activeDirectory(of: provider)
            let run = runner(for: provider, directory: directory)
            let result = await Result { try await run() }
            guard !Task.isCancelled else { return }
            guard directory == activeDirectory(of: provider) else { continue }
            if case .success(nil) = result { continue }
            apply(result, to: provider)
            return
        }
    }

    func state(for provider: UsageProvider) -> UsageState {
        states[provider] ?? .loading
    }

    func monitor(interval: Duration = .seconds(300)) async {
        while !Task.isCancelled {
            await UsageService.$startsServers.withValue(false) { await refresh(minimumAge: 60) }
            do { try await Task.sleep(for: interval) } catch { break }
        }
    }

    func refresh(minimumAge: TimeInterval = 0) async {
        guard !isRefreshing, Date().timeIntervalSince(lastRefresh ?? .distantPast) >= minimumAge else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        await load(providers)
        if !Task.isCancelled { lastRefresh = Date() }
    }

    private func load(_ providers: [UsageProvider]) async {
        await withTaskGroup(of: (UsageProvider, String?, Result<ProviderUsage?, Error>).self) { group in
            for provider in providers {
                let directory = activeDirectory(of: provider)
                let run = runner(for: provider, directory: directory)
                group.addTask { (provider, directory, await Result { try await run() }) }
            }
            for await (provider, directory, result) in group
            where self.providers.contains(provider) && !Task.isCancelled && directory == activeDirectory(of: provider) {
                apply(result, to: provider)
            }
        }
    }

    private func apply(_ result: Result<ProviderUsage?, Error>, to provider: UsageProvider) {
        switch result {
        case .success(let usage?): states[provider] = .loaded(usage)
        case .success(nil): states[provider] = .signedOut
        case .failure(let error):
            guard !(error is CancellationError), !(error is UsageNotRefreshed), (error as? URLError)?.code != .cancelled else { return }
            states[provider] = .failed(error.localizedDescription, last: state(for: provider).usage)
        }
    }
}

private extension Result where Failure == Error {
    init(catching body: () async throws -> Success) async {
        do { self = .success(try await body()) }
        catch { self = .failure(error) }
    }
}
